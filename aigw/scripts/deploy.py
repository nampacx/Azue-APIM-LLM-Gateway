"""HEIMDAL deploy script (Python only; wraps the Azure CLI + the `aigateway` CLI extension).

Usage:
    python scripts/deploy.py --check-models            # list Foundry models available in swedencentral
    python scripts/deploy.py                           # deploy infra + MCP function + write .env
    python scripts/deploy.py --skip-infra              # re-publish function + refresh .env only

    HEIMDAL_ENABLE_OLLAMA=true python scripts/deploy.py ...   # also wire a local Ollama via ngrok (scripts/ollama_tunnel.py)
"""
from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import zipfile
from pathlib import Path

import ollama_tunnel

ROOT = Path(__file__).resolve().parent.parent
AZ = shutil.which("az") or "az"
GATEWAY_API = "2026-11-01"
# Shared with infra/main.bicep (loadJsonContent) and the notebooks: models, tiers, demo users.
CONFIG = json.loads((ROOT / "infra" / "config" / "heimdal.json").read_text(encoding="utf-8"))


def az(*args: str, check: bool = True, capture: bool = True) -> str:
    proc = subprocess.run([AZ, *args], capture_output=capture, text=True)
    if check and proc.returncode != 0:
        sys.exit(f"az {' '.join(args[:3])} failed:\n{proc.stderr or proc.stdout}")
    return (proc.stdout or "").strip()


def az_json(*args: str):
    return json.loads(az(*args, "-o", "json"))


def declared_models() -> list[dict]:
    """The `models` array of infra/config/heimdal.json."""
    return CONFIG["models"]


def check_models(location: str) -> None:
    print(f"Models available in {location} (Foundry/AIServices):")
    try:
        available = az_json("cognitiveservices", "model", "list", "-l", location)
    except SystemExit as e:
        print(e)
        print("\nCould not list models (missing permission?). Verify in the Foundry portal instead.")
        return
    index: dict[str, set[str]] = {}
    for m in available:
        index.setdefault(m["model"]["name"].lower(), set()).add(m["model"]["version"])
    for m in declared_models():
        versions = index.get(m["model"].lower(), set())
        if not versions:
            status = "NOT FOUND in this region/subscription"
        elif m["version"] in versions:
            status = f"OK (version {m['version']})"
        else:
            status = f"VERSION MISMATCH: declared {m['version']}, available {', '.join(sorted(versions))}"
        print(f"  {m['name']:<18} {m['model']:<18} {status}")


def current_mcp_key(rg: str, app: str) -> str:
    """The Function's mcp_extension key, or "" (no function yet / no code published yet)."""
    out = az("functionapp", "keys", "list", "-g", rg, "-n", app, "-o", "json", check=False)
    try:
        return (json.loads(out or "{}").get("systemKeys") or {}).get("mcp_extension", "")
    except json.JSONDecodeError:
        return ""


def signed_in_principal() -> tuple[str, str]:
    """(object id, principal type) of the az login identity, for the notebook data-plane roles."""
    oid = az("ad", "signed-in-user", "show", "--query", "id", "-o", "tsv", check=False)
    if oid:
        return oid, "User"
    account = json.loads(az("account", "show", "-o", "json", check=False) or "{}")
    if (account.get("user") or {}).get("type") == "servicePrincipal":
        oid = az("ad", "sp", "show", "--id", account["user"]["name"], "--query", "id", "-o", "tsv", check=False)
        if oid:
            return oid, "ServicePrincipal"
    print("Could not resolve the signed-in principal; skipping notebook role assignments.")
    return "", "User"


def deploy_infra(args) -> dict:
    # Local Ollama via ngrok (no-op unless HEIMDAL_ENABLE_OLLAMA=true): URL, models and tunnel credentials for main.bicepparam.
    os.environ.update(ollama_tunnel.ensure())
    az("group", "create", "-n", args.resource_group, "-l", args.location, "--tags", "project=heimdal")
    env = os.environ.copy()
    env["HEIMDAL_PRINCIPAL_ID"], env["HEIMDAL_PRINCIPAL_TYPE"] = signed_in_principal()
    # Redeploy: pass the current MCP key so Bicep keeps the tool server's x-functions-key header intact.
    previous = az("deployment", "group", "show", "-g", args.resource_group, "-n", "heimdal-main",
                  "--query", "properties.outputs.functionAppName.value", "-o", "tsv", check=False)
    if previous:
        env["HEIMDAL_MCP_KEY"] = current_mcp_key(args.resource_group, previous)
    print("Deploying Bicep...")
    cmd = [AZ, "deployment", "group", "create", "-g", args.resource_group, "-n", "heimdal-main",
           "-f", str(ROOT / "infra" / "main.bicep"), "-p", str(ROOT / "infra" / "main.bicepparam"),
           "--query", "properties.outputs", "-o", "json"]
    proc = subprocess.run(cmd, capture_output=True, text=True, env=env)
    if proc.returncode != 0:
        sys.exit(f"Deployment failed:\n{proc.stderr}")
    return {k: v["value"] for k, v in json.loads(proc.stdout).items()}


def read_outputs(args) -> dict:
    out = az_json("deployment", "group", "show", "-g", args.resource_group, "-n", "heimdal-main",
                  "--query", "properties.outputs")
    return {k: v["value"] for k, v in out.items()}


def publish_function(rg: str, app: str) -> None:
    src = ROOT / "src" / "shield-mcp"
    zip_path = Path(tempfile.gettempdir()) / "shield-mcp.zip"
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED) as z:
        for f in src.rglob("*"):
            if f.is_file() and "__pycache__" not in f.parts and f.name != "local.settings.json":
                z.write(f, f.relative_to(src))
    print("Publishing S.H.I.E.L.D. MCP function...")
    az("functionapp", "deployment", "source", "config-zip", "-g", rg, "-n", app,
       "--src", str(zip_path), "--build-remote", "true")


def wire_mcp_key(rg: str, app: str, gateway: str) -> str:
    """Put the Function's mcp_extension key into the gateway's `shield-mcp` tool server (x-functions-key header).

    First deployment: Bicep created the tool server with a placeholder because the Function had no key yet.
    UNVERIFIED: the PATCH body mirrors infra/modules/ai-gateway.bicep; a full `deploy.py --skip-infra`-style
    redeploy with HEIMDAL_MCP_KEY set is the fallback if the service rejects a partial update.
    """
    key = ""
    for _ in range(20):
        key = current_mcp_key(rg, app)
        if key:
            break
        time.sleep(15)
    if not key:
        sys.exit("mcp_extension system key not available yet; re-run with --skip-infra in a minute.")
    sub = az("account", "show", "--query", "id", "-o", "tsv")
    url = (f"https://management.azure.com/subscriptions/{sub}/resourceGroups/{rg}/providers/Microsoft.ApiManagement"
           f"/aigateways/{gateway}/workspaces/default/toolServers/shield-mcp?api-version={GATEWAY_API}")
    got = subprocess.run([AZ, "rest", "--method", "get", "--url", url, "-o", "json"], capture_output=True, text=True)
    if got.returncode != 0:
        print(f"WARNING: could not read the tool server: {got.stderr.strip()}")
        return key
    endpoints = json.loads(got.stdout)["properties"]["endpoints"]
    for ep in endpoints:
        ep["authentication"] = {"headers": [{"name": "x-functions-key", "value": key}]}
    body = json.dumps({"properties": {"endpoints": endpoints}})
    result = subprocess.run([AZ, "rest", "--method", "patch", "--url", url, "--body", body], capture_output=True, text=True)
    if result.returncode != 0:
        print("WARNING: could not patch the tool server with the Function key (UNVERIFIED call).\n"
              f"{result.stderr.strip()}\nThe key is stored as HEIMDAL_MCP_KEY; run `azd provision` to push it through Bicep.")
    else:
        print("Wired Function MCP key into the gateway tool server 'shield-mcp'.")
    return key


def write_env(args, out: dict) -> None:
    host = out["gatewayHostname"]
    lines = [
        f"HEIMDAL_SUBSCRIPTION_ID={az('account', 'show', '--query', 'id', '-o', 'tsv')}",
        f"HEIMDAL_RESOURCE_GROUP={args.resource_group}",
        f"HEIMDAL_LOCATION={args.location}",
        f"HEIMDAL_GATEWAY_NAME={out['gatewayName']}",
        f"HEIMDAL_GATEWAY_URL=https://{host}",
        f"HEIMDAL_LLM_BASE_URL=https://{host}/default/models/openai/v1",
        # UNVERIFIED path: check the tool server's runtime URL in the AI Gateway portal and override it here if it differs.
        f"HEIMDAL_MCP_URL=https://{host}/default/mcp/shield-mcp",
        f"HEIMDAL_FOUNDRY_ACCOUNT={out['foundryAccountName']}",
        f"HEIMDAL_FOUNDRY_PROJECT={out['foundryProjectName']}",
        f"HEIMDAL_FOUNDRY_PROJECT_ENDPOINT=https://{out['foundryAccountName']}.services.ai.azure.com/api/projects/{out['foundryProjectName']}",
        f"HEIMDAL_FUNCTION_APP={out['functionAppName']}",
        f"HEIMDAL_APPINSIGHTS={out['appInsightsName']}",
        f"HEIMDAL_LOG_WORKSPACE_ID={out['logAnalyticsWorkspaceId']}",
    ]
    if str(out.get("ollamaEnabled", "")).lower() == "true":
        lines.append(f"HEIMDAL_OLLAMA_MODELS={os.environ.get('HEIMDAL_OLLAMA_MODELS', '')}")
    for user in (u["name"] for u in CONFIG["demoUsers"]):
        # Needs the `aigateway` CLI extension (https://aka.ms/aigateway-cli-install).
        key = az("aigateway", "api-key", "list-secrets", "--gateway-name", out["gatewayName"], "-g", args.resource_group,
                 "--name", user, "--query", "primaryKey", "-o", "tsv")
        lines.append(f"HEIMDAL_KEY_{user.upper().replace('-', '_')}={key}")
    (ROOT / ".env").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"Wrote {ROOT / '.env'} (git-ignored). Open notebooks/00_setup_asgard.ipynb next.")


def azd_hook() -> None:
    """Post-deploy hook for `azd up`: read azd environment variables, wire the MCP key and write .env."""
    e = os.environ
    args = argparse.Namespace(resource_group=e["AZURE_RESOURCE_GROUP"], location=e.get("AZURE_LOCATION", "swedencentral"))
    out = {
        "gatewayName": e["HEIMDAL_GATEWAY_NAME"], "gatewayHostname": e["HEIMDAL_GATEWAY_HOSTNAME"],
        "foundryAccountName": e["HEIMDAL_FOUNDRY_ACCOUNT"], "foundryProjectName": e["HEIMDAL_FOUNDRY_PROJECT"],
        "functionAppName": e["HEIMDAL_FUNCTION_APP"], "appInsightsName": e["HEIMDAL_APPINSIGHTS"],
        "logAnalyticsWorkspaceId": e["HEIMDAL_LOG_WORKSPACE_ID"],
        "ollamaEnabled": e.get("HEIMDAL_OLLAMA_ENABLED", "false"),
    }
    key = wire_mcp_key(args.resource_group, out["functionAppName"], out["gatewayName"])
    # Remember the key in the azd environment: main.parameters.json passes it to Bicep on the next
    # `azd provision`, so the tool server's key header is not reset to the placeholder.
    if e.get("HEIMDAL_MCP_KEY") != key:
        subprocess.run([shutil.which("azd") or "azd", "env", "set", "HEIMDAL_MCP_KEY", key], check=True,
                       capture_output=True, text=True)
    write_env(args, out)


def main() -> None:
    p = argparse.ArgumentParser(description="Deploy HEIMDAL (Azure AI Gateway) to Azure")
    p.add_argument("--resource-group", default="rg-hmdl-aigw-dev")
    p.add_argument("--location", default="swedencentral")
    p.add_argument("--check-models", action="store_true")
    p.add_argument("--skip-infra", action="store_true")
    args = p.parse_args()

    if args.check_models:
        check_models(args.location)
        return

    out = read_outputs(args) if args.skip_infra else deploy_infra(args)
    publish_function(args.resource_group, out["functionAppName"])
    wire_mcp_key(args.resource_group, out["functionAppName"], out["gatewayName"])
    write_env(args, out)


if __name__ == "__main__":
    main()
