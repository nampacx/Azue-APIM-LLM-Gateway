# 🌈 Bifrost – what is defined in the AI Gateway

> 💡 **TL;DR:** This is the **inventory** of everything created in the Azure AI Gateway (nicknamed **Bifrost**) and the file that defines it: one gateway, two model providers, registered models, a set of aliases, one runtime API key per user, one MCP tool server and one telemetry exporter.
>
> ⚠️ **Status:** written from the [2026-11-01 resource reference](https://learn.microsoft.com/azure/templates/microsoft.apimanagement/2026-11-01/aigateways). It compiles with Bicep but has **never been deployed**. Bicep has no type definitions for these resources yet, so property names and values are not validated. Items marked 🧪 are guesses to confirm on the first deployment.

| | Section | In one line |
|---|---|---|
| 🏰 | 1. The gateway | `Microsoft.ApiManagement/aigateways`, managed identity, backend subnet |
| 🔌 | 2. Providers and models | Foundry (+ optional local Ollama), registered models |
| 🏷️ | 3. Aliases | the names clients put in `model` |
| 🔨 | 4. Limits | tokens per minute and a daily budget per caller |
| 🔑 | 5. Users and keys | one runtime API key per demo user |
| 🛡️ | 6. MCP tool server | the S.H.I.E.L.D. Function |
| 👁️ | 7. Telemetry | Application Insights exporter |
| 🔐 | 8. Security model | who authenticates how |

---

## 🗂️ Where it is defined

| Defined in | Creates |
|---|---|
| [`infra/config/heimdal.json`](../infra/config/heimdal.json) | models, tier mapping, limits, demo users |
| [`infra/modules/network.bicep`](../infra/modules/network.bicep) | VNet + subnet delegated to `Microsoft.App/environments` for the gateway's backend traffic |
| [`infra/modules/ai-gateway.bicep`](../infra/modules/ai-gateway.bicep) | gateway, providers, models, aliases, keys, tool server, telemetry exporter |
| [`infra/modules/rbac.bicep`](../infra/modules/rbac.bicep) | demo operator roles (the gateway's own *Foundry User* role is in `ai-gateway.bicep`) |
| [`infra/modules/mcp-function.bicep`](../infra/modules/mcp-function.bicep) | the Function app that answers MCP calls |

---

## 🏰 1. The gateway

| Setting | Value |
|---|---|
| 📦 Resource | `Microsoft.ApiManagement/aigateways` (API version `2026-11-01`) |
| 🏷️ Name | `aigw-hmdl-<suffix>` (3–24 lowercase characters) |
| 📏 SKU | parameter `gatewaySku`, default `Premium` (the value the CLI quickstart returns) 🧪 |
| 🪪 Identity | **system-assigned managed identity** (calls Foundry) |
| 🌐 Network | public runtime endpoint; backend traffic leaves through the delegated subnet |
| 📍 Region | `swedencentral` is a supported region |

The service creates a read-only workspace named `default`. Everything below lives in it.

---

## 🔌 2. Providers and models

| Provider | Type | Endpoint | Auth |
|---|---|---|---|
| `asgard-foundry` | `Foundry` | `https://<foundry>.openai.azure.com` | gateway managed identity |
| `asgard-ollama` (optional) | `Custom` | `https://<your>.ngrok-free.app/v1` | secret headers `Authorization: Basic …` and `ngrok-skip-browser-warning` |

A **registered model** points at an existing deployment. Nothing is deployed by registering. Every `OpenAI`-format deployment from [`heimdal.json`](../infra/config/heimdal.json) is registered with the endpoints it serves (`v1/chat/completions` and `v1/responses`, or `v1/embeddings`).

> 🚫 **Not registered:** `MAI-Thinking-1`. The old APIM backend used a different base path (`/mai/v1`) and a request rewrite. The new provider schema documents no equivalent, so the model is deployed with `HEIMDAL_ENABLE_MAI=true` but **not** reachable through the gateway.

---

## 🏷️ 3. Aliases

| Alias | Backends (priority order) | Use |
|---|---|---|
| `tier-pym` | `gpt-6-luna` | small model |
| `tier-stark` | `gpt-5-6-terra` | medium model |
| `tier-thanos` | `gpt-6-1-sol` | large model |
| `heimdal-auto` | pym → stark → thanos | **fallback chain** (priorities + `fallback` policy), not routing. See [routing.md](routing.md) |
| one per deployment | that deployment | explicit choice, same name as the deployment |
| one per Ollama model | that model | name with `:` and `_` replaced by `-` |

---

## 🔨 4. Limits

Every alias carries two inline policies. Both count per caller (`counterKey: identity`) across the whole workspace (`scope: workspace`). 🧪 Whether alias-level policies with workspace scope behave like this is unverified; the [migration guide](https://learn.microsoft.com/azure/ai-gateway/migrate-api-management) places token limits on model registrations and rate limits on one `default` workspace baseline.

| Policy | Value | Note |
|---|---|---|
| `tokenLimit` | `tokenLimits.perMinute` (`5000`) tokens per minute | the same for everyone |
| `costLimit` `daily-budget` | `costLimits.standardDaily` (`5`) US dollars per day | `tony-stark` gets `premiumDaily` (`50`) through an `overrides` entry on his key |

> ⚠️ The old design gave the premium tier a bigger **token** limit (100 000 vs 5 000 per minute). The `tokenLimit` policy has no per-caller override, only `costLimit` has. The premium tier is therefore a bigger **dollar** budget, not a bigger rate limit.

---

## 🔑 5. Users and keys

One `apiKeys` resource per entry of `demoUsers`: `thor`, `loki`, `hulk`, `black-widow` (standard) and `tony-stark` (premium). The key **is** the identity. See [user.md](user.md).

---

## 🛡️ 6. MCP tool server

| | |
|---|---|
| Name / path | `shield-mcp` / `shield-mcp` |
| Type | `mcp`, one endpoint to `https://<function>/runtime/webhooks/mcp` |
| Backend auth | secret header `x-functions-key` with the Function's `mcp_extension` key |
| Policy | `requestRateLimit` 30 calls per minute per caller 🧪 (placement unverified) |
| Transport | `streamableHttp` (the only value in the schema) |

🦸 Tools served by the Function: `list_avengers`, `get_avenger`, `get_mission_status`, `locate_infinity_stone`.

> 🔒 The Function only accepts calls from the gateway's backend subnet (access restrictions, default action `Deny`). The service endpoint on the subnet is kept from the APIM design 🧪.

---

## 👁️ 7. Telemetry

One `ApplicationInsights` exporter (`heimdal-appinsights`) with `payloadCapture: false`, so no prompts or completions are stored.

> 🚫 **Gone:** the APIM loggers, diagnostics, `llm-emit-token-metric` dimensions, the `ApiManagementGatewayLlmLog` table and the Azure Monitor workbook. The shape of the new telemetry is unverified, so no dashboard or KQL is shipped for it.

---

## 🔐 8. Security model

| | Hop | How it authenticates |
|---|---|---|
| 🧑‍💻 → 🌈 | Caller → gateway | **runtime API key** as `Authorization: Bearer` (gateway-wide, one per user) |
| 🌈 → 🧠 | Gateway → Foundry | **managed identity** with *Foundry User* |
| 🌈 → 🦙 | Gateway → Ollama | secret header with ngrok basic auth |
| 🌈 → 🛡️ | Gateway → Function | secret header with the function key **and** the Function only accepts the gateway subnet |

> ⚠️ **Demo only:** public endpoint and long-lived keys. A runtime key grants gateway-wide access. For real use prefer Microsoft Entra runtime access and private endpoints.
