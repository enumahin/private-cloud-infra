# Deployment checklist & step-by-step guide

Single guide for **pre-flight checks** and **first-time execution** from your workstation (Mac/Linux). Paths are relative to the repo root `proxmox-private-cloud/`.

**See also:** [README.md](README.md) (architecture diagram) · [ansible/README.md](ansible/README.md) (full playbook order) · [INSTALLATION_AND_CONFIGURATION_GUIDE.md](INSTALLATION_AND_CONFIGURATION_GUIDE.md) (role reference)

---

## Prerequisites

- **Proxmox VE** reachable; root or API credentials
- **Terraform** ≥ 1.0 · **Ansible** installed
- **SSH** from workstation to Terraform-assigned IPs
- **Ubuntu** VM/LXC template on Proxmox (e.g. `ubuntu-22.04-standard`)

---

## Part A — Pre-deployment checklist

### 1. Terraform

- [ ] **Proxmox credentials** in `terraform.tfvars` or env (do not commit secrets):
  - **Token (recommended):** `pm_api_token_id` = `user@realm!tokenid` (e.g. `root@pam!terraform`), `pm_api_token_secret`
  - **Or password:** `pm_user`, `pm_password`
  - `pm_api_url` — e.g. `https://192.168.1.108:8006/api2/json`
- [ ] **Ubuntu template** uploaded; set `ubuntu_template` / `vm_template` in tfvars
- [ ] **Networking:** default is single LAN — `use_az_bridges = false`, `vmbr0`, gateway `192.168.1.254` (see [Quick single-LAN example](#quick-single-lan-example-vmbr0--1921681024) below)
- [ ] **Node IPs** `.80–.87` on `192.168.1.0/24` (defaults in `variables.tf`)
- [ ] `terraform init` succeeds

### 2. Ansible

- [ ] **Inventory:** static `ansible/inventory.ini` **or** dynamic `ansible/inventory/terraform_inventory.py` / `python/dynamic_inventry.py`
- [ ] **Collections:** `ansible-galaxy collection install community.docker community.postgresql`
- [ ] **K8s join:** plan two-phase `02-k8s.yml` (master first → set `k8s_join_token` / `k8s_ca_cert_hash` in `group_vars/k8s.yml` → workers)

### 3. Optional tooling

- [ ] **Python:** `pip install psycopg2-binary` for `python/check_db_replication.py`
- [ ] **Go CLI:** set `dbLXCIDs` in `go/cmd/main.go` from `pct list` (db1–db3, db-lb)

### 4. GitOps / Argo CD

- [ ] Set **`spec.source.repoURL`** in `gitops/cluster/argocd/application-root.yaml`
- [ ] Run **`07-ingress.yml`** before **`13-app-deployments.yml`** (UI: **`https://argocd.alienworkspace.dev`** via Cloudflare Tunnel)
- [ ] Configure **`cloudflared_tunnel_id`** in **`group_vars/proxmox.yml`**; ensure inventory has **`[proxmox]`** (`server` / `192.168.1.108`); run **`20-cloudflared.yml`** after apps are up
- [ ] DNS route **`server.alienworkspace.dev`** to the same tunnel (`cloudflared tunnel route dns …`)
- [ ] Default **`group_vars/ci_cd.yml`**: GitLab bundled PG + Sonar embedded DB (`apps_postgres_via_lb: false` for those apps)

---

## Part B — Step-by-step execution

### Step 1: Terraform

```bash
cd terraform
cp env.example env.local    # or cp terraform.tfvars.example terraform.tfvars
# Edit credentials; defaults already use single LAN 192.168.1.x / vmbr0
source env.local            # if using env.local
terraform init
terraform plan
terraform apply
terraform output            # note IPs; lb_ip for db-lb
```

On Proxmox: `pct list` — note CT IDs for **db1**, **db2**, **db3**, **db-lb**.

**API unreachable from Mac?** See [Troubleshooting → Proxmox unreachable](#proxmox-unreachable) or [terraform/RUN_ON_PROXMOX_HOST.md](terraform/RUN_ON_PROXMOX_HOST.md).

### Step 2: Inventory

**Static** — edit `ansible/inventory.ini` (`ansible_host` = Terraform IPs without `/24`).

**Dynamic** — from repo root:

```bash
ansible-inventory -i ansible/inventory/terraform_inventory.py --list
```

### Step 3: Ansible collections

```bash
ansible-galaxy collection install community.docker community.postgresql
```

### Step 4: Ansible playbooks (safe order)

**Do not** run all playbooks in numeric order (`03` before `05` breaks Patroni JDBC when **`apps_postgres_via_lb: true`**).

| Phase | Playbooks |
|-------|-----------|
| Base | `01-setup.yml` → `02-k8s.yml` |
| Database | `05-databases.yml` → `18-loadbalancer.yml` → `19-app-postgres-bootstrap.yml` (skip `18`/`19` if `apps_postgres_via_lb: false`) |
| Docker apps | `03-ci-cd.yml` → `04-observability.yml` |
| K8s platform | `07-ingress.yml` → `08-storage.yml` → `13-app-deployments.yml` |

**Kubernetes two-phase:**

```bash
cd ansible
INV="-i inventory/terraform_inventory.py"   # or inventory.ini

ansible-playbook $INV playbooks/01-setup.yml
ansible-playbook $INV playbooks/02-k8s.yml --limit k8s_master
# On master: kubeadm token create --print-join-command
# Set k8s_join_token + k8s_ca_cert_hash in group_vars/k8s.yml
ansible-playbook $INV playbooks/02-k8s.yml --limit k8s_workers
```

**Continue (minimal lab):**

```bash
ansible-playbook $INV playbooks/05-databases.yml
ansible-playbook $INV playbooks/18-loadbalancer.yml
ansible-playbook $INV playbooks/19-app-postgres-bootstrap.yml
ansible-playbook $INV playbooks/03-ci-cd.yml
ansible-playbook $INV playbooks/04-observability.yml
ansible-playbook $INV playbooks/07-ingress.yml
ansible-playbook $INV playbooks/13-app-deployments.yml
ansible-playbook $INV playbooks/16-registry-config.yml
# After cloudflared tunnel create + DNS routes on Proxmox (incl. server.alienworkspace.dev):
ansible-playbook $INV playbooks/20-cloudflared.yml
```

Full loop (Keycloak, Vault, backups, hardening, …): **[ansible/README.md § Safest run order](ansible/README.md#safest-run-order)**.

**Public URLs (Cloudflare):** `https://gitlab.alienworkspace.dev`, `https://sonar.alienworkspace.dev`, `https://argocd.alienworkspace.dev`, `https://server.alienworkspace.dev` (Proxmox UI), registry `https://gitlab-registry.alienworkspace.dev`

### Step 5: Optional — Python / Go

```bash
pip install psycopg2-binary
python3 python/check_db_replication.py

go build -o lab ./go/cmd/main.go
./lab db status
```

### Step 6: GitOps

1. Edit `gitops/cluster/argocd/application-root.yaml` → your Git **`repoURL`**
2. See [gitops/README.md](gitops/README.md)

---

## Quick single-LAN example (vmbr0 / 192.168.1.0/24)

Defaults in `variables.tf` already match; optional `terraform.tfvars` snippet:

```hcl
use_multi_az              = true
use_az_bridges            = false
bridge                    = "vmbr0"
gateway                   = "192.168.1.254"
k8s_worker_count          = 1
create_observability_vm   = false
k8s_master_ip             = "192.168.1.80/24"
k8s_worker1_ip            = "192.168.1.81/24"
localstack_ip             = "192.168.1.82/24"
ci_cd_ip                  = "192.168.1.83/24"
lb_ip                     = "192.168.1.84/24"
db1_ip                    = "192.168.1.85/24"
db2_ip                    = "192.168.1.86/24"
db3_ip                    = "192.168.1.87/24"
k8s_master_ram            = 7168
k8s_worker_ram            = 5120
ci_cd_ram                 = 12288
```

Mirror the same IPs (no `/24`) in `ansible/inventory.ini`. Skip `04-observability.yml` (obs is in-cluster via GitOps).

---

## Troubleshooting

| Issue | What to do |
|-------|------------|
| Terraform auth failed | Check `pm_api_url`, token (`root@pam!name`) or `pm_user` / `pm_password` |
| Template not found | Upload Ubuntu template; fix `ubuntu_template` |
| Bridge missing | Keep `use_az_bridges = false` (vmbr0) or create vmbr10/11/12 if enabling AZ bridges |
| Ansible unreachable | Fix `ansible_host`; test `ssh root@<ip>` |
| `02-k8s` workers fail | Set `k8s_join_token`, `k8s_ca_cert_hash` in `group_vars/k8s.yml` |
| `05-databases` fails | Match Terraform IPs; check `journalctl -u etcd` / `journalctl -u patroni` |
| Argo CD Ingress webhook timeout | Re-run `07-ingress.yml` with `ingress_helm_extra_args` (admission webhooks disabled in `group_vars/ingress.yml`) |

### Proxmox unreachable

If `dial tcp …:8006: connect: no route to host`:

1. `ping` and `nc -zv <proxmox-ip> 8006` from the same machine that runs Terraform
2. Confirm `pm_api_url` IP matches the Proxmox host
3. Open port **8006** on Proxmox / host firewall
4. **IPv6:** try `curl -4 -k https://<ip>:8006/api2/json/version`; use `/etc/hosts` alias if needed
5. **SSH works, API doesn’t:** run Terraform on the Proxmox host — [terraform/RUN_ON_PROXMOX_HOST.md](terraform/RUN_ON_PROXMOX_HOST.md)
