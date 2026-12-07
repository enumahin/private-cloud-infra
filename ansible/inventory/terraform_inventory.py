#!/usr/bin/env python3
"""
Dynamic Ansible inventory backed by Terraform outputs.

Usage examples:
  ansible-inventory -i ansible/inventory/terraform_inventory.py --list
  ansible-playbook -i ansible/inventory/terraform_inventory.py ansible/playbooks/01-setup.yml
"""

import json
import os
import subprocess
import sys
from pathlib import Path


def _run_terraform_output(terraform_dir: Path) -> dict:
    cmd = ["terraform", f"-chdir={terraform_dir}", "output", "-json"]
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, check=True)
        return json.loads(proc.stdout)
    except subprocess.CalledProcessError as exc:
        sys.stderr.write(
            "Failed to read Terraform outputs. "
            "Run 'terraform init' and ensure state exists.\n"
        )
        sys.stderr.write(exc.stderr or "")
        return {}
    except json.JSONDecodeError:
        sys.stderr.write("Terraform output was not valid JSON.\n")
        return {}


def _val(tf: dict, key: str, default=None):
    return tf.get(key, {}).get("value", default)


def build_inventory(terraform_dir: Path) -> dict:
    tf = _run_terraform_output(terraform_dir)
    ssh_user = os.environ.get("ANSIBLE_SSH_USER", "devops")

    master_ip = _val(tf, "k8s_master_ip")
    worker_ips = _val(tf, "k8s_worker_ips", [])
    ci_cd_ip = _val(tf, "ci_cd_ip")
    # Optional legacy VM; empty when create_observability_vm=false (in-cluster GitOps obs).
    obs_ip = _val(tf, "observability_ip")
    localstack_ip = _val(tf, "localstack_ip")
    db_by_az = _val(tf, "db_lxc_by_az", {})
    postgres_primary_ip = _val(tf, "postgres_primary_ip")
    lb_ip = _val(tf, "lb_ip")

    hostvars = {}
    groups = {
        "all": {"hosts": []},
        "k8s_master": {"hosts": []},
        "k8s_workers": {"hosts": []},
        "k8s": {"children": ["k8s_master", "k8s_workers"]},
        "ci_cd": {"hosts": []},
        "observability": {"hosts": []},
        "localstack": {"hosts": []},
        "databases": {"hosts": []},
        "loadbalancer": {"hosts": []},
        # Capability groups mirror static inventory structure.
        "ingress": {"children": ["k8s_master"]},
        "metallb": {"children": ["k8s_master"]},
        "storage": {"children": ["k8s_master"]},
        "vault_k8s": {"children": ["k8s_master"]},
        "logging": {"children": ["k8s_master"]},
        "keycloak": {"children": ["k8s_master"]},
        "app_deployments": {"children": ["k8s_master"]},
        "ehr_uhp": {"children": ["k8s_master"]},
        "registry_config": {"children": ["ci_cd"]},
        "openstack_integration": {"children": ["ci_cd"]},
        "dns": {"children": ["ci_cd"]},
        "backups": {"children": ["databases", "ci_cd"]},
        "proxmox": {"hosts": []},
        "nfs_server": {"children": ["proxmox"]},
    }

    # Bare-metal PVE for Cloudflare Tunnel (not a Terraform guest).
    proxmox_ip = os.environ.get("PROXMOX_HOST", "192.168.1.108")
    proxmox_user = os.environ.get("PROXMOX_SSH_USER", "root")
    if proxmox_ip:
        host = "server"
        groups["proxmox"]["hosts"].append(host)
        hostvars[host] = {
            "ansible_host": proxmox_ip,
            "ansible_user": proxmox_user,
        }

    if master_ip:
        host = "k8s-master"
        groups["k8s_master"]["hosts"].append(host)
        hostvars[host] = {"ansible_host": master_ip, "ansible_user": ssh_user, "az": "az1"}

    for idx, ip in enumerate(worker_ips, start=1):
        host = f"k8s-worker{idx}"
        groups["k8s_workers"]["hosts"].append(host)
        hostvars[host] = {
            "ansible_host": ip,
            "ansible_user": ssh_user,
            "az": "az1" if idx == 1 else "az2",
        }

    if ci_cd_ip:
        host = "ci-cd"
        groups["ci_cd"]["hosts"].append(host)
        hostvars[host] = {"ansible_host": ci_cd_ip, "ansible_user": ssh_user, "az": _val(tf, "ci_cd_az", "az1")}

    if obs_ip:
        host = "observability-vm"
        groups["observability"]["hosts"].append(host)
        hostvars[host] = {
            "ansible_host": obs_ip,
            "ansible_user": ssh_user,
            "az": _val(tf, "observability_az", "az2"),
        }

    if localstack_ip:
        host = "localstack-vm"
        groups["localstack"]["hosts"].append(host)
        hostvars[host] = {
            "ansible_host": localstack_ip,
            "ansible_user": ssh_user,
            "az": _val(tf, "localstack_az", "az1"),
        }

    for az_key in ("az1", "az2", "az3"):
        db = db_by_az.get(az_key)
        if not db:
            continue
        host = db.get("hostname")
        ip = db.get("ip")
        if host and ip:
            groups["databases"]["hosts"].append(host)
            hostvars[host] = {"ansible_host": ip, "ansible_user": ssh_user, "az": az_key}

    if lb_ip:
        host = "db-lb"
        groups["loadbalancer"]["hosts"].append(host)
        hostvars[host] = {
            "ansible_host": lb_ip,
            "ansible_user": ssh_user,
            "az": "az1",
        }

    # Group vars from Terraform.
    groups["all"]["vars"] = {
        "postgres_primary_ip": postgres_primary_ip,
        "lb_ip": lb_ip,
    }

    # Populate all.hosts from known hosts.
    groups["all"]["hosts"] = sorted(hostvars.keys())
    inventory = {"_meta": {"hostvars": hostvars}}
    inventory.update(groups)
    return inventory


def main() -> int:
    script_dir = Path(__file__).resolve().parent
    default_tf_dir = script_dir.parent.parent / "terraform"
    terraform_dir = Path(os.environ.get("TF_DIR", str(default_tf_dir))).resolve()

    inventory = build_inventory(terraform_dir)
    args = sys.argv[1:]
    if "--list" in args:
        print(json.dumps(inventory, indent=2))
        return 0
    if "--host" in args:
        print(json.dumps({}))
        return 0
    # Default to list for compatibility.
    print(json.dumps(inventory, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
