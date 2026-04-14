# Pre-deployment checklist

Complete these before running Terraform and Ansible.

---

## 1. Terraform

- [ ] **Proxmox credentials**  
  Set in `terraform.tfvars` or env (avoid committing secrets):
  - `pm_api_url` — e.g. `https://192.168.0.108:8006/api2/json`
  - `pm_user` — e.g. `root@pam`
  - `pm_password` — your Proxmox password (replace `<proxmox-password>`)

- [ ] **Ubuntu template**  
  Ensure the LXC/VM template exists on Proxmox:
  - `ubuntu_template` = `local:vztmpl/ubuntu-22.04-standard_22.04-1_amd64.tar.zst` (or your template ID).
  - Upload the template in Proxmox if needed.

- [ ] **Bridges**
  - **Single-bridge (recommended for first run):** Set `use_multi_az = false` in `variables.tf` or `terraform.tfvars`. All VMs/LXCs use **vmbr0** and gateway **192.168.0.1**.
  - **Multi-AZ:** If `use_multi_az = true`, create **vmbr10**, **vmbr11**, **vmbr12** on the Proxmox host (or set `az1_bridge = "vmbr0"` etc. to use vmbr0 for all).

- [ ] **IPs and gateway**  
  If using a single bridge (vmbr0) with gateway 192.168.0.1, either:
  - Set `use_multi_az = false` and use the `gateway` variable (192.168.0.1); then set node IPs in the **192.168.0.0/24** range (e.g. k8s_master_ip = "192.168.0.81/24", ...), or
  - Keep multi-AZ and set `use_single_gateway = true` so all AZs use 192.168.0.1.

- [ ] **Provider**  
  Terraform Proxmox provider must be installed (e.g. `terraform init` with a `required_providers` block or manual provider install).

---

## 2. Ansible

- [ ] **Inventory**  
  - **Option A (static):** Use `ansible/inventory.ini`. Align `ansible_host` IPs with your Terraform node IPs (and gateway 192.168.0.1 / vmbr0 if single-bridge).
  - **Option B (dynamic):** From repo root:  
    `ansible-inventory -i python/dynamic_inventry.py --list`  
    Use `-i python/dynamic_inventry.py` when running playbooks so IPs and `az` come from Terraform outputs.

- [ ] **Kubernetes join (02-k8s)**  
  Workers need `k8s_join_token` and `k8s_ca_cert_hash` from the master. Two options:
  1. **Two-phase:** Run playbook on **k8s_master** only first. On the master, run:
     - `kubeadm token create --print-join-command`
     - Extract token and discovery-token-ca-cert-hash from the output.
     - Set in `group_vars/k8s.yml` or host vars: `k8s_master_host`, `k8s_join_token`, `k8s_ca_cert_hash`, then run the playbook again (workers only or full).
  2. Or use a play that fetches the join command from the master and runs join on workers (requires Ansible facts from master).

- [ ] **Ansible collections**  
  For Docker and PostgreSQL tasks:  
  `ansible-galaxy collection install community.docker community.postgresql`  
  (Or add to `requirements.yml` and install.)

---

## 3. Python

- [ ] **Replication check script**  
  `python/check_db_replication.py` uses primary/replica IPs. It reads from env (e.g. `PRIMARY`, `REPLICAS`) or defaults to multi-AZ IPs. Install: `pip install psycopg2-binary` (or `psycopg2`).

---

## 4. Go CLI

- [ ] **LXC IDs**  
  After `terraform apply`, note the Proxmox CT IDs for db1, db2, db3 (Proxmox UI or `pct list`). Update `go/cmd/main.go` → `dbLXCIDs` (e.g. `"db1": "101"`) to match. Build: `go build -o lab ./go/cmd/main.go`.

---

## 5. GitOps / ArgoCD (after cluster is up)

- [ ] **Repo URL**  
  In `gitops/cluster/argocd/application-root.yaml`, set `spec.source.repoURL` to your Git repo URL (replace `YOUR_ORG`).

---

## 6. Suggested deployment order

1. Create `terraform.tfvars` with Proxmox credentials and, if needed, `use_multi_az = false` and node IPs in your subnet.
2. `cd terraform && terraform init && terraform plan && terraform apply`
3. Wait for VMs/LXCs to boot; note LXC IDs for db1/db2/db3 and **`db-lb`** (module **`lb`**).
4. Update `ansible/inventory.ini` with actual IPs from Terraform (or use dynamic inventory); set **`db-lb`** to **`terraform output lb_ip`** if using the load balancer LXC.
5. Run Ansible: `01-setup.yml` → `02-k8s.yml` (master first, then add token/hash and run for workers) → `04-observability.yml` → `05-databases.yml` → **`18-loadbalancer.yml`** (Terraform **`lb_ip`**) → **`19-app-postgres-bootstrap.yml`** when **`apps_postgres_via_lb`** (default) → **`03-ci-cd.yml`** → **`17-keycloak.yml`** and other app playbooks as needed.
6. Update Go CLI LXC IDs and build; optionally run `lab db status` and `lab replication check`.
7. When the cluster is ready, install ArgoCD and point it at `gitops/` (update repo URL first).

---

## Quick single-bridge example (vmbr0, 192.168.0.1)

In `terraform.tfvars`:

```hcl
use_multi_az = false
# gateway is already 192.168.0.1, bridge = vmbr0

# Use IPs in your 192.168.0.0/24 range, e.g.:
k8s_master_ip  = "192.168.0.81/24"
k8s_worker1_ip = "192.168.0.82/24"
k8s_worker2_ip = "192.168.0.83/24"
ci_cd_ip       = "192.168.0.84/24"
obs_ip         = "192.168.0.85/24"
db1_ip         = "192.168.0.86/24"
db2_ip         = "192.168.0.87/24"
db3_ip         = "192.168.0.88/24"
```

Then update `ansible/inventory.ini` with the same IPs (without `/24`) so Ansible can reach the hosts.
