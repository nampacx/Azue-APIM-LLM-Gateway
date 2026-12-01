# 🛡️ How does the gateway know who is calling?

> 💡 **TL;DR:** Each demo user has their own **runtime API key**. The key is the identity: limits and budgets count per key. There is no Entra sign-in in this demo.
>
> ⚠️ Not deployed or tested. Written against the [AI Gateway concepts](https://learn.microsoft.com/azure/ai-gateway/concepts).

| User | Tier | Daily budget |
|---|---|---|
| `thor`, `loki`, `hulk`, `black-widow` | standard | `costLimits.standardDaily` |
| `tony-stark` | premium | `costLimits.premiumDaily` |

All values come from [heimdal.json](../infra/config/heimdal.json).

---

## 🗺️ The big picture

```mermaid
flowchart LR
  U[user] -->|Bearer key| G[gateway]
  G --> K{which key?}
  K -->|counter per key| L[tokenLimit + costLimit]
  K -->|override for tony-stark| B[bigger daily budget]
```

---

## 1. 🔑 Keys

[ai-gateway.bicep](../infra/modules/ai-gateway.bicep) creates one `apiKeys` resource per demo user, named like the user. [deploy.py](../scripts/deploy.py) reads each primary key with `az aigateway api-key list-secrets` and writes `HEIMDAL_KEY_<USER>` to `.env`.

Clients send it as `Authorization: Bearer <key>`. The key is never forwarded to Foundry.

> ⚠️ A runtime key is **gateway-wide**: it can call every alias and tool server. Keys in `.env` are demo-grade. Delete them with `az aigateway api-key delete` when you are done.

---

## 2. 🔨 What counts per key

| Policy | Counter |
|---|---|
| `tokenLimit` | tokens per minute per key (🧪 shared across aliases if workspace scope works as assumed) |
| `costLimit` | dollars per day per key, premium override by key id |
| MCP `requestRateLimit` | calls per minute per key |

---

## 3. 🚫 What changed

| Was (APIM) | Now |
|---|---|
| subscription = user, product = tier | key = user, tier = cost override |
| 5 000 vs 100 000 tokens per minute | same token limit, different daily budget |
| `x-agent` header as a metric dimension | not read by the gateway |
| key in URL rejected with 400 | not checked in this repo |

---

## 4. 🧪 Not implemented

- Microsoft Entra runtime access (role *AI Gateway Models User*) instead of keys.
- Telemetry attributes from token claims (`telemetryExporters.telemetry.attributes`).
