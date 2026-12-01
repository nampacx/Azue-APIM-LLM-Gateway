# 🔍 How a request flows through the AI Gateway

> 💡 **TL;DR:** A client sends an OpenAI-style request to the gateway with its **runtime API key**. The gateway resolves the **alias** in `model`, applies the alias **policies** (token limit, daily budget), calls the **backend** with its own identity and exports telemetry. MCP calls take the same door and end at the Azure Function.
>
> ⚠️ **Status:** this flow follows the [AI Gateway docs](https://learn.microsoft.com/azure/ai-gateway/overview) and the 2026-11-01 resource reference. It has **not been deployed or tested**. Runtime URLs marked 🧪 are unconfirmed.

| Step | What | Where |
|---|---|---|
| 1 | 🧑‍💻 Client calls an alias | `POST https://<host>/default/models/openai/v1/chat/completions` |
| 2 | 🔑 Key identifies the caller | `Authorization: Bearer <runtime key>` |
| 3 | 🔨 Policies | `tokenLimit`, `costLimit` on the alias |
| 4 | 🏷️ Alias → model | priority and failover rules |
| 5 | 🧠 Backend call | managed identity to Foundry, or basic auth to Ollama |
| 6 | 👁️ Telemetry | Application Insights exporter |

---

## 🗺️ The big picture

```mermaid
flowchart LR
  C[Client<br/>Bearer key] --> G[AI Gateway<br/>alias + policies]
  G -->|managed identity| F[Foundry models]
  G -.->|optional, basic auth| O[Ollama via ngrok]
  G -->|x-functions-key, subnet only| M[Azure Function<br/>S.H.I.E.L.D. MCP]
  G --> T[(Application Insights)]
```

---

## 1. 🧑‍💻 Calling models

| API | Path |
|---|---|
| Chat completions | `/default/models/openai/v1/chat/completions` |
| Responses | `/default/models/openai/v1/responses` 🧪 |
| Embeddings | `/default/models/openai/v1/embeddings` 🧪 |

Only the chat path is confirmed by the [CLI quickstart](https://learn.microsoft.com/azure/ai-gateway/get-started-cli). The gateway publishes a fixed set of inference routes (`/openai/v1/chat/completions`, `/openai/v1/responses`, `/openai/v1/embeddings`, `/v1/messages`). Other Azure OpenAI operations have no route.

```python
from openai import OpenAI
c = OpenAI(base_url="https://<host>/default/models/openai/v1", api_key="<runtime key>")
c.chat.completions.create(model="heimdal-auto", messages=[{"role": "user", "content": "Who guards the Bifrost?"}])
```

The helpers in [heimdal_helpers.py](../notebooks/heimdal_helpers.py) (`client()`, `ask()`, `respond()`, `embed()`) wrap this.

---

## 2. 🔨 Limits and identity

The key is the identity (see [user.md](user.md)). A `tokenLimit` and a `costLimit` count per key. Exceeding a limit is rejected by the gateway; the status code is 🧪 unverified (the APIM version returned 429 for tokens, 403 for quotas), and the notebooks assume 429. Numbers and the premium difference: [ai-gateway-definition.md](ai-gateway-definition.md#-4-limits).

---

## 3. 🏷️ Alias to model

See [routing.md](routing.md). The response `model` field tells which deployment answered. The old `x-heimdal-*` headers no longer exist.

---

## 4. 🛡️ MCP

The `shield-mcp` tool server forwards to the Function's MCP extension and injects `x-functions-key`. The Function accepts only the gateway's backend subnet.

```python
await mcp_calls([("list_avengers", {})], user="thor")   # notebooks/heimdal_helpers.py
```

🧪 The runtime URL of a tool server is not documented in what this repo used. `HEIMDAL_MCP_URL` is written as `https://<host>/default/mcp/shield-mcp` by [deploy.py](../scripts/deploy.py). Confirm it in the AI Gateway portal and fix `.env` if it differs.

### 🔑 Wiring the function key

The Function has no key before its code is published. [deploy.py](../scripts/deploy.py) (`wire_mcp_key`) reads the `mcp_extension` key after publish and patches the tool server's endpoint authentication. The key is also stored as `HEIMDAL_MCP_KEY`, so a later Bicep run passes it back in.

---

## 5. 🤖 Foundry agents

The Bicep Foundry connection `bifrost-apim` (an `ApiManagement` connection with a subscription key) was **removed**. To use the gateway from Foundry Agent Service, add the AI Gateway to your project in the Foundry portal (**Manage > Gateways**, [docs](https://learn.microsoft.com/azure/foundry/configuration/enable-ai-api-management-gateway-portal)) and set `HEIMDAL_FOUNDRY_CONNECTION` in `.env`. The Foundry UI integration is rolling out gradually.

---

## 6. 👁️ Telemetry

The exporter sends gateway telemetry to Application Insights. Its schema was not checked, so no KQL or workbook is shipped. The queries in [heimdal_helpers.py](../notebooks/heimdal_helpers.py) still target the old APIM tables and **will not work**.

---

## 7. 🚚 What moved from APIM

| Was (APIM) | Now (AI Gateway) |
|---|---|
| Product + subscription | runtime API key |
| `api-key` header | `Authorization: Bearer` |
| `/bifrost/v1/...` | `/default/models/openai/v1/...` |
| router policy + named values | aliases (no content routing) |
| `llm-token-limit` per product | `tokenLimit` for all + `costLimit` override for premium |
| `shield-mcp` HTTP API | `shield-mcp` tool server |
| backends `asgard-foundry`, `asgard-ollama` | providers with the same names |
| `asgard-foundry-mai` backend | not carried over |
| workbook, `ApiManagementGatewayLlmLog` | not carried over |
| `foundry-connection.bicep` | portal step |
