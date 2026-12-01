# 🔀 Routing – what changed with the AI Gateway

> 💡 **TL;DR:** The old Bifrost router picked a model per prompt (length, complexity heuristic, LLM classifier) with APIM policy code. The AI Gateway has **no policy code**, so that router is **gone**. What remains is **aliases**: stable names that map to one or more backend models with priorities, weights and failover.

| | Before (APIM) | Now (AI Gateway) |
|---|---|---|
| 🧠 Pick a model by prompt length | ✅ `router-mode=length` | ❌ removed |
| 🧠 Pick a model by complexity | ✅ heuristic or LLM classifier | ❌ removed |
| 🎛️ Change settings live | ✅ named values + `set_router()` | ❌ edit the alias, redeploy |
| 🎯 Force a tier | ✅ `model="tier-stark"` | ✅ alias `tier-stark` |
| 🏷️ Name a deployment | ✅ any deployment name | ✅ alias with the deployment's name |
| 🔁 Failover | ❌ | ✅ `heimdal-auto` |
| 📣 Routing decision in response headers | ✅ `x-heimdal-*` | ❌ the response `model` field only |

---

## 🗺️ The big picture

```mermaid
flowchart LR
  C[client<br/>model = alias] --> A{alias}
  A -->|tier-pym| P[gpt-6-luna]
  A -->|tier-stark| S[gpt-5-6-terra]
  A -->|tier-thanos| T[gpt-6-1-sol]
  A -->|heimdal-auto| P
  P -.->|429 or 5xx| S
  S -.->|429 or 5xx| T
```

---

## 1. 🏷️ Aliases

Defined in [ai-gateway.bicep](../infra/modules/ai-gateway.bicep), tier mapping in `tierModels` of [heimdal.json](../infra/config/heimdal.json).

| Alias | Behaviour |
|---|---|
| `tier-pym`, `tier-stark`, `tier-thanos` | always that one model |
| `heimdal-auto` | `selectionOrder: ['priority']`, priorities 0, 1, 2 = pym, stark, thanos |
| `<deployment name>` | always that deployment |

---

## 2. 🔁 What `heimdal-auto` really does

It always starts at priority 0 (`gpt-6-luna`). It moves to the next priority only when the failure rule matches: `@cel(failure.statusCode == 429 || failure.statusCode >= 500)`, with `maxRetryAttempts` set to the number of fallbacks.

> ⚠️ This is **availability failover, not prompt routing**. A hard prompt still goes to the small model. The CEL expression and the failure fields are 🧪 unverified.

---

## 3. 🧪 Options to get routing back (not implemented)

| Option | Status | Catch |
|---|---|---|
| `autoModelSelection` on an alias (model router: Balanced, Quality, Cost) | **preview** | not GA, parameters are not adapted per model |
| `when` CEL conditions on `backendModels` | not tried | unclear which request fields CEL can read |
| `agentHooks` (`preModelCall`) calling your own endpoint | not tried | needs a service you run |
| Keep an API Management instance in front for routing | not tried | two gateways to operate |
