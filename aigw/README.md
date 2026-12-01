# 🌈 HEIMDAL – Azure AI Gateway as an LLM & Agent Gateway

> 🧭 This is the **Azure AI Gateway** version. The original API Management version lives in [`../apim/`](../apim/README.md); see the [root README](../README.md) for the comparison. Run every command in this folder.

> 👁️ *"I see everything."* – Heimdall, guardian of the Bifrost

> 💡 **TL;DR:** A **showcase and playground** for the **Azure AI Gateway** service (`Microsoft.ApiManagement/aigateways`, generally available) in front of Microsoft Foundry models and an MCP server. One `azd up` is meant to deploy it. **It is a demo, not a production template.**
>
> ⚠️ **Migration status:** this repo was reworked from API Management (APIM v2 with AI gateway policies) to the new AI Gateway service. The Bicep compiles, but it was **never deployed or tested**: Bicep has no type definitions for the new resource types yet, so property names are copied from the [2026-11-01 reference](https://learn.microsoft.com/azure/templates/microsoft.apimanagement/2026-11-01/aigateways) and not validated. The notebooks were **not** rewritten. Expect to fix things on the first deployment.

| ✅ Kept | 🔁 Changed | 🚫 Removed (no equivalent in the AI Gateway) |
|---|---|---|
| Foundry models behind one endpoint | `model` is now an **alias** | prompt-based router (length, complexity, LLM classifier) |
| per-user identity and token limit | runtime **API key** per user instead of an APIM subscription | live router tuning (`set_router`, named values) |
| MCP server (Azure Function) behind the gateway | MCP is a **tool server** | `x-heimdal-*` response headers, `x-agent` metric dimension |
| optional local Ollama via ngrok | Ollama is a **custom model provider** | per-tier token limits (premium gets a bigger **dollar** budget instead) |
| Application Insights telemetry | exporter instead of APIM loggers | workbook, KQL helpers, MAI-Thinking-1 routing, Foundry Bicep connection |

> 🚧 **Upgrading an existing environment?** Provision into a **fresh** environment (or run `azd down --purge` first). The APIM instance from the old version would keep billing, and the subnet changes its delegation from `Microsoft.Web/serverFarms` to `Microsoft.App/environments`, which is likely to be rejected while APIM occupies it.

📚 **Docs:** [📖 story.md](story.md) (partly outdated) · [🌈 docs/ai-gateway-definition.md](docs/ai-gateway-definition.md) – what is defined · [🔍 docs/ai-gateway-integration.md](docs/ai-gateway-integration.md) – how a request flows, what moved from APIM · [🛡️ docs/user.md](docs/user.md) – identity · [🔀 docs/routing.md](docs/routing.md) – aliases instead of a router · [🦙 docs/local-ollama.md](docs/local-ollama.md) – local Ollama

---

## 🗺️ The big picture

```mermaid
flowchart LR
  subgraph Clients
    U[thor / loki / hulk / black-widow / tony-stark]:::c
    N[Notebooks · Agent Framework]:::c
  end
  U & N -->|Bearer runtime key| G
  subgraph Bifrost[Azure AI Gateway · Sweden Central]
    G[alias → model<br/>tokenLimit · costLimit] 
    T[tool server shield-mcp]
  end
  G -->|managed identity| F[Foundry<br/>gpt-6-luna · gpt-5-6-terra · gpt-6-1-sol · embeddings]
  G -.->|optional| O[🦙 Ollama via ngrok]
  T -->|subnet only| FN[Azure Function · S.H.I.E.L.D. MCP]
  G --> AI[(Application Insights)]
  classDef c fill:#eef
```

---

## 🚀 Deploy with `azd`

> 💡 **TL;DR:** Set `AZURE_LOCATION`, run `azd up`. The postdeploy hook wires the Function key into the tool server and writes `.env`.

**Prereqs:** [Azure Developer CLI](https://learn.microsoft.com/azure/developer/azure-developer-cli/install-azd), Azure CLI **2.75.0 or later**, the **`aigateway` CLI extension** (`curl -fsSL https://aka.ms/aigateway-cli-install | sh`, or `irm https://aka.ms/aigateway-cli-install-ps | iex`), Python 3.11+, the `Microsoft.ApiManagement` resource provider registered, permission to create resources and role assignments, and quota for the models. Sign in to both: `azd auth login` **and** `az login`.

```bash
python -m venv .venv                              # then activate it
pip install -r requirements.txt
azd auth login && az login
azd env new dev
azd env set AZURE_LOCATION swedencentral
azd up
```

| Step | 🔧 What happens |
|---|---|
| 0. preprovision | [scripts/ollama_tunnel.py](scripts/ollama_tunnel.py) prepares the optional local Ollama. No-op unless `HEIMDAL_ENABLE_OLLAMA=true` |
| 1. provision | [infra/azd/main.bicep](infra/azd/main.bicep) creates `rg-hmdl-aigw-<env>` and deploys [infra/main.bicep](infra/main.bicep) |
| 2. deploy | publishes the Function in [src/shield-mcp](src/shield-mcp) |
| 3. postdeploy | [scripts/azd_hook.py](scripts/azd_hook.py) patches the tool server with the Function key, stores `HEIMDAL_MCP_KEY`, reads each user's runtime key and writes `.env` |

> ⚠️ **Costs:** the gateway, Foundry deployments, the Function and Log Analytics are billed while deployed. Remove everything with `azd down --purge`.

### 🎚️ azd parameters

| 🔑 Variable | Bicep parameter | Default | Meaning |
|---|---|---|---|
| `AZURE_LOCATION` | `location` | – | **required**, use `swedencentral` |
| `HEIMDAL_ENABLE_MAI` | `enableMai` | `false` | deploys `MAI-Thinking-1` in Foundry (needs quota). **Not** registered in the gateway |
| `HEIMDAL_ENABLE_OLLAMA` | `enableOllama` | `false` | adds the local Ollama provider, see [docs/local-ollama.md](docs/local-ollama.md) |
| `HEIMDAL_OLLAMA_MODEL`, `HEIMDAL_OLLAMA_NGROK_DOMAIN` | – (hook) | `gemma4:e4b`, empty | Ollama models and fixed ngrok domain |
| `HEIMDAL_MCP_KEY`, `HEIMDAL_OLLAMA_URL`, `HEIMDAL_OLLAMA_MODELS`, `HEIMDAL_OLLAMA_AUTH` | set by hooks | empty | do not set by hand |

> ⚠️ **Not an azd variable:** gateway SKU (`gatewaySku`, default `Premium`), models, tiers, limits and demo users. Edit [infra/config/heimdal.json](infra/config/heimdal.json) or [infra/main.bicepparam](infra/main.bicepparam), then run `azd provision`.

### 🛠️ Alternative: Python scripts (no azd)

```bash
python scripts/deploy.py --check-models    # are the models in swedencentral?
python scripts/deploy.py                   # deploy, writes .env
python scripts/teardown.py                 # remove it again
```

---

## 🧪 What you can try

| ❓ Question | 📓 Notebook | State |
|---|---|---|
| How does a client call models through the gateway? | `01_bifrost_basic_call` | ⚠️ not updated |
| Who used how many tokens? | `02_all_seeing_eye_usage` | ⚠️ KQL targets old APIM tables |
| Pick the model by prompt size or difficulty? | `03`, `04` | ⛔ obsolete, no router |
| Throttle one user only? | `05_mjolnir_token_limits` | ⚠️ not updated |
| MCP tools through the gateway? | `06_shield_mcp_via_bifrost` | ⚠️ MCP URL unconfirmed |
| Agents through the gateway? | `07`, `08` | ⚠️ `07` needs a portal-made connection |
| A local model behind the gateway? | `09_local_ollama_via_bifrost` | ⚠️ not updated |

Open `notebooks/` in VS Code with the `.venv` kernel. The notebooks read `.env` from the repo root.

---

## 📦 What's inside

| Path | Purpose |
|---|---|
| `infra/` | Bicep: network, monitoring, Foundry + deployments, AI Gateway, RBAC, Function app |
| `infra/config/heimdal.json` | single source of truth for models, tiers, limits and demo users |
| `src/shield-mcp/` | Python Azure Function (MCP extension) with MCU tools |
| `azure.yaml`, `infra/azd/` | `azd up` entry point and hooks |
| `scripts/` | `deploy.py`, `teardown.py`, `azd_hook.py`, `ollama_tunnel.py` |
| `notebooks/` | demos `00`–`09` and the shared [heimdal_helpers.py](notebooks/heimdal_helpers.py) |
| `docs/` | see the list at the top |

### 🦸 Naming (MCU theme)
`rg-hmdl-aigw-<env>` · `aigw-hmdl-<suffix>` (gateway, max 24 characters) · `vnet-hmdl-bfrst-*` · `aif-hmdl-sgrd-*` / `proj-hmdl-vngrs` · `*-hmdl-llsng-*` (monitoring) · `func-hmdl-shld-mcp-*` · users `thor, loki, hulk, black-widow, tony-stark` · tiers `pym` / `stark` / `thanos`.

---

## ⚠️ Known notes / caveats
- 🧪 **Unverified guesses** (confirm on the first deployment): SKU name `Premium`, the `fallback` policy semantics of `heimdal-auto`, workspace-scoped counters and the tool server `requestRateLimit`, the tool server runtime URL, model endpoint paths for Foundry, the delegated subnet size and the kept service endpoint for the Function.
- 🔒 The Function only accepts traffic from the gateway's backend subnet. Calling it directly returns 403.
- 🔑 A runtime API key is gateway-wide. Keep `.env` private.
- 📊 No dashboard is shipped: the gateway telemetry schema was not checked.
- 🗓️ Gateways on the earlier `Microsoft.ApiManagement/service` resource type with the AIGateway SKU should migrate to `aigateways` before **January 15, 2027** ([docs](https://learn.microsoft.com/azure/ai-gateway/ai-gateway-resource)). This repo uses the new type from the start.
- 🔓 Demo only: public endpoint and long-lived keys.

---

## 📄 License

Released under the [MIT License](../LICENSE), © 2026 Michael Kokonowskyj.

> ⚠️ **Unofficial demo.** The Marvel-inspired names (Heimdall, Bifrost, Avengers, S.H.I.E.L.D. and others) are only a naming theme. This project is not affiliated with or endorsed by Marvel or Disney. Marvel and the character names are trademarks of their owners; the MIT license covers this code only.
