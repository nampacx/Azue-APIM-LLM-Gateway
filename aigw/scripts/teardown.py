"""Delete the HEIMDAL resource group (and purge soft-deleted Foundry accounts)."""
import argparse
import shutil
import subprocess

AZ = shutil.which("az") or "az"


def run(*args: str) -> None:
    print("> az", " ".join(args))
    subprocess.run([AZ, *args], check=False)


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--resource-group", default="rg-hmdl-aigw-dev")
    p.add_argument("--yes", action="store_true", help="skip confirmation")
    args = p.parse_args()
    if not args.yes and input(f"Delete resource group {args.resource_group}? [y/N] ").lower() != "y":
        return
    run("group", "delete", "-n", args.resource_group, "--yes")
    print("Foundry accounts are soft-deleted; purge them if you want to reuse the same names:")
    print("  az cognitiveservices account list-deleted / purge")
    print("If this environment was created by the APIM version of this repo, also purge the APIM instance:")
    print("  az apim deletedservice list / purge")


if __name__ == "__main__":
    main()
