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
- [ ] **Where Terraform runs:** the live **state is on the Proxmox host** (`/root/terraform`). Sync the repo code there and run from there — [terraform/RUN_ON_PROXMOX_HOST.md](terraform/RUN_ON_PROXMOX_HOST.md)
- [ ] **`terraform plan` shows no changes** for existing guests before you add anything (code mirrors live sizes; see [terraform/README.md § Live-aligned state](terraform/README.md#live-aligned-state-and-drift-policy))
- [ ] **New VMs:** cloud-init template **`ubuntu-2404-32g`** (VMID 9001) exists and **`cloudinit_ssh_keys`** is set in `terraform.tfvars`

### 2. Ansible

- [ ] **Inventory:** static `ansible/inventory.ini` **or** dynamic `ansible/inventory/terraform_inventory.py` / `python/dynamic_inventry.py`
- [ ] **Collections:** `ansible-galaxy collection install community.docker community.postgresql`
- [ ] **K8s join:** a full `02-k8s.yml` run creates the join token on the master and joins workers in the same run. To add **one** worker to a live cluster, limit to it and pass a fresh token (Step 4 → *Add a worker*)
- [ ] **K8s version pin:** `k8s_package_version` in `group_vars/k8s.yml` matches the control plane (`kubectl get nodes`)

### 3. Optional tooling

- [ ] **Python:** `pip install psycopg2-binary` for `python/check_db_replication.py`
- [ ] **Go CLI:** set `dbLXCIDs` in `go/cmd/main.go` from `pct list` (db1–db3, db-lb)

### 4. GitOps / Argo CD

- [ ] Set **`spec.source.repoURL`** in `gitops/cluster/argocd/application-root.yaml`
- [ ] Run **`07-ingress.yml`** before **`13-app-deployments.yml`** (UI: **`https://argocd.alienworkspace.dev`** via Cloudflare Tunnel)
- [ ] Configure **`cloudflared_tunnel_id`** in **`group_vars/proxmox.yml`**; ensure inventory has **`[proxmox]`** (`server` / `192.168.1.108`); run **`20-cloudflared.yml`** after apps are up
- [ ] DNS route **`server.alienworkspace.dev`** to the same tunnel (`cloudflared tunnel route dns …`)
- [ ] Default **`group_vars/ci_cd.yml`**: GitLab bundled PG (`apps_postgres_via_lb: false` for it); **`run_sonarqube: false`** — SonarQube runs on 192.168.1.64
- [ ] Tunnel routes are data: **`cloudflared_ingress`** in `group_vars/proxmox.yml` mirrors the live config — dry-run `20-cloudflared.yml --check --diff` before applying

### 5. Observability & backups

- [ ] **`create_observability_vm = true`** (VM exists) and host **`observability-vm`** in `[observability]` of `inventory.ini` — [OBSERVABILITY.md](OBSERVABILITY.md)
- [ ] **PBS** datastore `usb-backup` mounted and job `nightly-pbs-usb` enabled — [BACKUP_AND_RESTORE.md](BACKUP_AND_RESTORE.md)

---

## Part B — Step-by-step execution

### Step 1: Terraform

**Existing lab (normal case)** — state lives on the Proxmox host:

```bash
# From the repo root on your workstation: sync code (never overwrite state/tfvars)
rsync -a --delete --exclude .terraform --exclude '*.tfstate*' --exclude terraform.tfvars \
  --exclude env.local --exclude '*.log' --exclude .terraform.lock.hcl --exclude .gitignore \
  -e "ssh -i ~/.ssh/id_ed25519_enumahin -o IdentitiesOnly=yes" terraform/ root@192.168.1.108:/root/terraform/
ssh -i ~/.ssh/id_ed25519_enumahin -o IdentitiesOnly=yes root@192.168.1.108
cd /root/terraform && terraform init && terraform plan     # expect: no changes to existing guests
terraform plan -target='module.instance.proxmox_vm_qemu.<new>[0]' -out=new.tfplan && terraform apply new.tfplan
terraform output
```

**Brand-new lab:**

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
| Host services | `23-nfs-server.yml` (before `08-storage.yml`) → `20-cloudflared.yml` |
| Docker apps | `03-ci-cd.yml` → `04-observability.yml` (VM stack **and** in-cluster Alloy; needs `02-k8s.yml`) |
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

**Add a worker to the running cluster** (touches only the new node; the master and existing workers are not re-run):

```bash
# Token from the master (1 h TTL)
JOIN=$(ssh root@192.168.1.108 'ssh devops@192.168.1.80 "sudo kubeadm token create --kubeconfig /etc/kubernetes/admin.conf --ttl 1h --print-join-command"')
TOKEN=$(echo "$JOIN" | sed -E 's/.*--token ([^ ]+).*/\1/'); HASH=$(echo "$JOIN" | sed -E 's/.*sha256:([0-9a-f]+).*/\1/')
ansible-playbook -i inventory.ini playbooks/02-k8s.yml --limit k8s-worker2 \
  --private-key ~/.ssh/id_ed25519_enumahin -e "k8s_join_token=$TOKEN k8s_ca_cert_hash=$HASH"
kubectl label node k8s-worker2 topology.kubernetes.io/zone=az2 topology.kubernetes.io/region=lab --overwrite
```

**Public URLs (Cloudflare):** `https://gitlab.alienworkspace.dev`, `https://sonar.alienworkspace.dev` (→ 192.168.1.64:9000), `https://argocd.alienworkspace.dev`, `https://grafana.alienworkspace.dev`, `https://server.alienworkspace.dev` (Proxmox UI), registry `https://gitlab-registry.alienworkspace.dev`, plus the app hostnames listed in `cloudflared_ingress`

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

### Step 7: Observability and backups

1. `ansible-playbook -i inventory.ini playbooks/04-observability.yml` → Grafana at `https://grafana.alienworkspace.dev` (route in `group_vars/proxmox.yml`, then `20-cloudflared.yml`). Admin password: [OBSERVABILITY.md §2](OBSERVABILITY.md#2-access).
2. Confirm nightly backups (PBS, set up by hand — [BACKUP_AND_RESTORE.md §6](BACKUP_AND_RESTORE.md#6-rebuilding-the-setup-operators)): `pvesm list pbs-usb`, `systemctl list-timers pbs-host-backup.timer`.

---

## Quick single-LAN example (vmbr0 / 192.168.1.0/24)

Defaults in `variables.tf` already match; optional `terraform.tfvars` snippet:

```hcl
use_multi_az              = true
use_az_bridges            = false
bridge                    = "vmbr0"
gateway                   = "192.168.1.254"
k8s_worker_count          = 2
create_observability_vm   = true
create_dhis2_vm           = true
create_ci_db              = true
create_localstack_vm      = false
k8s_master_ip             = "192.168.1.80/24"
k8s_worker1_ip            = "192.168.1.81/24"
k8s_worker2_ip            = "192.168.1.90/24"
obs_ip                    = "192.168.1.91/24"
dhis2_ip                  = "192.168.1.92/24"
ci_db_ip                  = "192.168.1.89/24"
ci_cd_ip                  = "192.168.1.83/24"
lb_ip                     = "192.168.1.84/24"
db1_ip                    = "192.168.1.85/24"
db2_ip                    = "192.168.1.86/24"
db3_ip                    = "192.168.1.87/24"
k8s_master_ram            = 4096
k8s_worker_ram            = 9216    # worker1
k8s_worker2_ram           = 12288
ci_cd_ram                 = 12288
ci_cd_cores               = 4
```

These are the variable defaults already (they mirror the live host). Mirror the same IPs (no `/24`) in `ansible/inventory.ini`.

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
