# 🦙 Local Ollama behind the gateway (optional)

> 💡 **TL;DR:** A model that runs **on your own machine** in [Ollama](https://ollama.com) can sit behind the same AI Gateway as the Foundry models. `scripts/ollama_tunnel.py` exposes it through an ngrok tunnel protected by basic auth. Bicep registers it as a **custom model provider** with one model and one alias per Ollama model.
>
> ⚠️ **Status:** the tunnel script was not modified apart from log text; it has not been re-run for this rework. The gateway side (custom provider, secret headers) was rewritten from the [2026-11-01 reference](https://learn.microsoft.com/azure/templates/microsoft.apimanagement/2026-11-01/aigateways/workspaces/modelproviders) and is **not deployed or tested**. It also assumes a gateway can reach an ngrok URL on the public internet.

---

## 🗺️ The big picture

```mermaid
flowchart LR
  C[client<br/>model = gemma4-e4b] --> G[AI Gateway<br/>alias gemma4-e4b]
  G -->|Basic auth header| N[ngrok tunnel]
  N --> O[Ollama :11434<br/>your machine]
```

---

## 1. 🚀 Turn it on

**Prereqs:** [Ollama](https://ollama.com/download), [ngrok](https://ngrok.com/download) and `ngrok config add-authtoken <token>` once.

```bash
azd env set HEIMDAL_ENABLE_OLLAMA true
azd env set HEIMDAL_OLLAMA_MODEL gemma4:e4b      # default; comma-separated for several
azd up                                           # or azd provision
```

| Variable | Default | Meaning |
|---|---|---|
| `HEIMDAL_ENABLE_OLLAMA` | `false` | `true` runs the hook and wires the provider |
| `HEIMDAL_OLLAMA_MODEL` | `gemma4:e4b` | models to serve |
| `HEIMDAL_OLLAMA_NGROK_DOMAIN` | empty | fixed ngrok domain, else the assigned URL |

The hook sets `HEIMDAL_OLLAMA_URL`, `HEIMDAL_OLLAMA_MODELS` and `HEIMDAL_OLLAMA_AUTH` for Bicep. Do not set these by hand.

---

## 2. 🔧 What the hook does

[ollama_tunnel.py](../scripts/ollama_tunnel.py) runs before provisioning.

| Step | What happens |
|---|---|
| 🦙 Ollama | checks that `ollama` is installed, starts `ollama serve` if nothing answers on `:11434`, pulls missing models |
| 🚇 ngrok | starts `ngrok http 11434` if no tunnel exists |
| 🔒 Protect | traffic policy with **basic auth** (generated secret) and a Host rewrite to `localhost` |
| ✅ Verify | 401 without credentials, model list with credentials |

Tagged models are served without `:` (`gemma4:e4b` becomes `gemma4-e4b`).

---

## 3. 🔌 What Bicep creates

In [ai-gateway.bicep](../infra/modules/ai-gateway.bicep), only when Ollama is on:

| Resource | Value |
|---|---|
| provider `asgard-ollama` | `Custom`, endpoint `<ngrok url>/v1`, secret headers `Authorization: Basic …` and `ngrok-skip-browser-warning` |
| model per Ollama model | endpoint `v1/chat/completions` → `/chat/completions` (`v1/embeddings` → `/embeddings` for names containing `embed`) |
| alias per Ollama model | same name, `:` and `_` replaced by `-`, same token limit and budget as the other aliases |

```python
ask("Who guards the Bifrost?", user="thor", model="gemma4-e4b", max_completion_tokens=400, reasoning_effort="none")
```

---

## 4. ⚠️ Gone since the APIM version

| Was | Now |
|---|---|
| gateway renamed `max_completion_tokens` to `max_tokens` for Ollama | **not done**: send `max_tokens` yourself if the model ignores `max_completion_tokens` |
| a `model-tier-*` named value could point a whole tier at Ollama | tiers are fixed in `heimdal.json`; point `tierModels` at the Ollama alias name only if you accept that the gateway has no fallback for a laptop that is off |
| `x-heimdal-route-reason: local-ollama;…` header | none |
| `BackendId` in `ApiManagementGatewayLogs` and the workbook section | none |
| `azd up` registered Ollama models in the Foundry connection | no Bicep connection any more (see [ai-gateway-integration.md](ai-gateway-integration.md#5--foundry-agents)) |

---

## 5. 🛠️ Operate it

- 🔁 The tunnel URL changes when ngrok restarts (unless you set a fixed domain). Run `azd provision` again.
- 🧠 Reasoning models (`qwen3.5`, `deepseek-r1`) think first. If the answer is empty, send `reasoning_effort="none"`.
- 🛑 `python scripts/ollama_tunnel.py --stop` stops the processes the hook started. Logs live in `.azure/<env>/` (`.ollama-tunnel/` without azd).
- 📶 Your machine must stay on. The free ngrok plan has a monthly transfer cap. Local inference is slower than Foundry.
- 🛠️ Without azd: `HEIMDAL_ENABLE_OLLAMA=true python scripts/deploy.py`.
