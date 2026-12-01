# 🌈 HEIMDAL – LLM & agent gateway on Azure, two ways

> 💡 **TL;DR:** The same demo (Foundry models, per-user limits, an MCP server, optional local Ollama) built **twice**: once on **Azure API Management** and once on the new **Azure AI Gateway** service. Each version is a self-contained folder with its own `azd` project, Bicep, scripts, notebooks and docs. Pick one and `cd` into it.

| | 🏛️ [`apim/`](apim/README.md) | 🌈 [`aigw/`](aigw/README.md) |
|---|---|---|
| Service | API Management (StandardV2) with AI gateway policies | Azure AI Gateway (`Microsoft.ApiManagement/aigateways`, GA) |
| Model routing | custom policy: prompt length, complexity heuristic, LLM classifier | aliases with priorities and a fallback policy, no prompt-based routing |
| Caller identity | APIM subscription key (`api-key`) per user, product per tier | runtime API key (`Bearer`) per user |
| Limits | tokens per minute per product | tokens per minute for all + daily dollar budget (premium override) |
| Observability | token metrics, LLM logs, workbook | Application Insights exporter, no dashboard yet |
| Status | ✅ the original, deployed and demoed | ⚠️ **never deployed or tested**, several 🧪 unverified details |
| Resource group | `rg-hmdl-<env>` | `rg-hmdl-aigw-<env>` |

> ⚠️ The two versions use different resource group names, so you can deploy both with the same azd environment name in one subscription. Do not share a resource group: names derive from the group id and would collide.

```bash
cd apim   # or: cd aigw
# then follow that folder's README ("Deploy with azd")
```

---

## 📦 Layout

| Path | Purpose |
|---|---|
| `apim/`, `aigw/` | one complete version each: `azure.yaml`, `infra/`, `scripts/`, `notebooks/`, `docs/`, `src/shield-mcp/`, `story.md`, `.env.example` |
| `apim/policies/` | the APIM policies (only in the APIM version) |
| `.claude/`, `.github/`, `AGENTS.md`, `CLAUDE.md` | agent instructions for the whole repo |
| `LICENSE` | MIT, covers both versions |

Code is **duplicated on purpose** (notebooks, the Function, shared helpers) so each folder runs on its own. A fix in one place has to be mirrored by hand.

---

## 📄 License

Released under the [MIT License](LICENSE), © 2026 Michael Kokonowskyj.

> ⚠️ **Unofficial demo.** The Marvel-inspired names (Heimdall, Bifrost, Avengers, S.H.I.E.L.D. and others) are only a naming theme. This project is not affiliated with or endorsed by Marvel or Disney. Marvel and the character names are trademarks of their owners; the MIT license covers this code only.
