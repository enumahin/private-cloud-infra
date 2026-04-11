#!/usr/bin/env python3
"""
Dynamic inventory for Ansible from Terraform outputs.
Outputs JSON with groups (databases, k8s_master, k8s_workers, ci_cd, observability)
and _meta.hostvars including ansible_host, ansible_user, and az (multi-AZ).
Run from repo root with Terraform state applied: terraform output -json <name>
"""
import json
import subprocess
import os

# Run `terraform output -json <name>` and return the parsed JSON value
def get_terraform_output(name):
    tf_dir = os.path.join(os.path.dirname(__file__), "..", "terraform")
    out = subprocess.run(
        ["terraform", "output", "-json", name],
        capture_output=True,
        text=True,
        cwd=tf_dir,
    )
    if out.returncode != 0 or not out.stdout.strip():
        return None
    return json.loads(out.stdout)


# Build and print a JSON Ansible inventory from Terraform outputs for DB and K8s hosts
def generate_inventory():
    inventory = {
        "_meta": {"hostvars": {}},
        "k8s_master": {"hosts": []},
        "k8s_workers": {"hosts": []},
        "ci_cd": {"hosts": []},
        "observability": {"hosts": []},
        "databases": {"hosts": []},
        "all": {"children": ["k8s_master", "k8s_workers", "ci_cd", "observability", "databases"]},
    }

    # Optional: k8s group for group_vars/k8s.yml
    inventory["k8s"] = {"children": ["k8s_master", "k8s_workers"]}

    hostvars = inventory["_meta"]["hostvars"]

    # K8s nodes by AZ from Terraform
    k8s_by_az = get_terraform_output("k8s_nodes_by_az")
    if k8s_by_az:
        for az, nodes in k8s_by_az.items():
            for n in nodes:
                name = n.get("name", "").replace(" ", "-")
                ip = n.get("ip", "")
                if not name or not ip:
                    continue
                # Strip /24 etc. for ansible_host if present
                ip_clean = ip.split("/")[0] if isinstance(ip, str) else ip
                hostvars[name] = {"ansible_host": ip_clean, "ansible_user": "root", "az": az}
                if n.get("role") == "master":
                    inventory["k8s_master"]["hosts"].append(name)
                else:
                    inventory["k8s_workers"]["hosts"].append(name)
    else:
        # Fallback: use legacy outputs
        master_ip = get_terraform_output("k8s_master_ip")
        worker_ips = get_terraform_output("k8s_worker_ips") or []
        if master_ip:
            ip = master_ip if isinstance(master_ip, str) else master_ip.get("value", "")
            ip_clean = ip.split("/")[0] if isinstance(ip, str) else ip
            hostvars["k8s-master"] = {"ansible_host": ip_clean, "ansible_user": "root", "az": "az1"}
            inventory["k8s_master"]["hosts"] = ["k8s-master"]
        for i, ip in enumerate(worker_ips or [], 1):
            ip_clean = (ip.split("/")[0] if isinstance(ip, str) else ip).strip('"')
            name = f"k8s-worker{i}"
            az = "az1" if i == 1 else "az2"
            hostvars[name] = {"ansible_host": ip_clean, "ansible_user": "root", "az": az}
            inventory["k8s_workers"]["hosts"].append(name)

    # CI/CD (az1)
    ci_ip = get_terraform_output("ci_cd_ip")
    if ci_ip:
        ip = ci_ip if isinstance(ci_ip, str) else ci_ip.get("value", ci_ip)
        ip_clean = str(ip).split("/")[0].strip('"')
        hostvars["ci-cd"] = {"ansible_host": ip_clean, "ansible_user": "root", "az": "az1"}
        inventory["ci_cd"]["hosts"] = ["ci-cd"]

    # Observability (az2)
    obs_ip = get_terraform_output("observability_ip")
    if obs_ip:
        ip = obs_ip if isinstance(obs_ip, str) else obs_ip.get("value", obs_ip)
        ip_clean = str(ip).split("/")[0].strip('"')
        hostvars["observability"] = {"ansible_host": ip_clean, "ansible_user": "root", "az": "az2"}
        inventory["observability"]["hosts"] = ["observability"]

    # Databases by AZ
    db_by_az = get_terraform_output("db_lxc_by_az")
    if db_by_az:
        for az, info in db_by_az.items():
            name = info.get("hostname", "")
            ip = info.get("ip", "")
            if name and ip:
                ip_clean = str(ip).split("/")[0].strip('"')
                hostvars[name] = {"ansible_host": ip_clean, "ansible_user": "root", "az": az}
                inventory["databases"]["hosts"].append(name)
    else:
        db_ips = get_terraform_output("db_lxc_ips") or []
        db_hosts = get_terraform_output("db_lxc_hostnames") or ["db1", "db2", "db3"]
        azs = ["az1", "az2", "az3"]
        for i, (hostname, ip) in enumerate(zip(db_hosts, db_ips)):
            ip_clean = str(ip).split("/")[0].strip('"') if ip else ""
            az = azs[i] if i < len(azs) else "az1"
            hostvars[hostname] = {"ansible_host": ip_clean, "ansible_user": "root", "az": az}
            inventory["databases"]["hosts"].append(hostname)

    # Primary DB IP for postgres_replication role
    primary_ip = get_terraform_output("postgres_primary_ip")
    if primary_ip:
        ip_clean = str(primary_ip).split("/")[0].strip('"')
        if "db1" in hostvars:
            hostvars["db1"]["postgres_primary_ip"] = ip_clean

    print(json.dumps(inventory, indent=2))


if __name__ == "__main__":
    generate_inventory()
