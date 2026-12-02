#!/usr/bin/env python3
"""Fill environment-specific GitOps values from Terraform outputs.

Run this after terraform apply, then commit the changed files before Argo CD syncs.
"""
import argparse
import json
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def terraform_outputs(env: str, terraform_dir: Path) -> dict[str, str]:
    result = subprocess.run(
        ["terraform", "output", "-json"],
        cwd=terraform_dir,
        check=True,
        capture_output=True,
        text=True,
    )
    raw = json.loads(result.stdout)
    return {key: value["value"] for key, value in raw.items()}


def replace_tokens(path: Path, values: dict[str, str], domain: str) -> bool:
    original = path.read_text(encoding="utf-8")
    updated = original
    for token, value in values.items():
        updated = updated.replace(f"__{token}__", str(value))
    if domain != "example.com":
        updated = updated.replace(".example.com", f".{domain}")
    if updated != original:
        path.write_text(updated, encoding="utf-8")
        return True
    return False


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--env", required=True, choices=["test", "staging", "prod"])
    parser.add_argument("--domain", default="example.com")
    parser.add_argument("--terraform-dir", type=Path)
    args = parser.parse_args()

    terraform_dir = args.terraform_dir or ROOT / "terraform" / "envs" / args.env
    outputs = terraform_outputs(args.env, terraform_dir)
    mapping = {
        "ACCOUNT_ID": outputs["account_id"],
        "CLUSTER_NAME": outputs["cluster_name"],
        "CLUSTER_ENDPOINT": outputs["cluster_endpoint"],
        "EXTERNAL_SECRETS_ROLE_ARN": outputs["external_secrets_role_arn"],
        "CERT_MANAGER_ROLE_ARN": outputs["cert_manager_role_arn"],
        "KARPENTER_CONTROLLER_ROLE_ARN": outputs["karpenter_controller_role_arn"],
        "KARPENTER_NODE_ROLE_ARN": outputs["karpenter_node_role_arn"],
        "INTERRUPTION_QUEUE": outputs["karpenter_interruption_queue_name"],
    }

    targets = [
        *sorted((ROOT / "gitops" / "values" / args.env).rglob("*.yaml")),
        *sorted((ROOT / "gitops" / "platform" / "overlays" / args.env).rglob("*.yaml")),
    ]
    changed = [path for path in targets if replace_tokens(path, mapping, args.domain)]
    for path in changed:
        print(f"updated {path.relative_to(ROOT)}")
    if not changed:
        print("no changes")
    print(f"rendered {len(targets)} files for {args.env}")


if __name__ == "__main__":
    main()

