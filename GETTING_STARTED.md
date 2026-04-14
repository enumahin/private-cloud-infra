# Execute This Project — Step by Step

Run these steps from your **workstation** (Mac/Linux). All paths are relative to the project root `proxmox-private-cloud/`.

---

## Prerequisites

- **Proxmox VE** host up and reachable; you have root (or API) credentials.
- **Terraform** installed (`terraform version` ≥ 1.0).
- **Ansible** installed (`ansible --version`).
- **SSH** access from workstation to the IPs Terraform will assign (same network or VPN).
- **Ubuntu** VM/LXC template on Proxmox (e.g. `ubuntu-22.04-standard`); see [Terraform variables](#step-1-configure-terraform) if the name differs.

---

## Step 1: Configure Terraform

1. Go to the Terraform directory:
   ```bash
   cd terraform
   ```

2. Set Proxmox credentials **either**:
   - **Option A — API token (recommended):** In Proxmox: Datacenter → Permissions → API Tokens → Add. Then set:
     - `pm_api_token_id` = **`user@realm!tokenid`** (e.g. `root@pam!terraform`) — the `!` is required.
     - `pm_api_token_secret` = the token secret.
   - **Option B — Password:** Set `pm_user` (e.g. `root@pam`) and `pm_password`.

   Use **Option A** if you see: *"your API TokenID username should contain a !"* — the provider expects token auth in the form `root@pam!mytoken`.

   **Environment:** `cp env.example env.local` → edit `TF_VAR_pm_api_token_id` and `TF_VAR_pm_api_token_secret` (or `TF_VAR_pm_user` / `TF_VAR_pm_password`) → `source env.local`.  
   **Or file:** `cp terraform.tfvars.example terraform.tfvars` → edit the same variables.

3. **(First run)** Use a single bridge (vmbr0) and gateway 192.168.0.1 so you don’t need extra bridges:
   - In `terraform.tfvars` add: `use_multi_az = false`
   - Or: `export TF_VAR_use_multi_az=false` before apply.
   - Ensure node IPs are in your subnet (e.g. 192.168.0.x). Edit `terraform.tfvars` or variables if needed (e.g. `k8s_master_ip = "192.168.0.81/24"`, etc.).

4. Initialize and apply:
   ```bash
   terraform init
   terraform plan    # review
   terraform apply   # type yes when prompted
   ```

5. Note the IPs Terraform prints (or run `terraform output`). You’ll use them for Ansible.

6. **(If using LXCs)** On the Proxmox host, run `pct list` and note the CT IDs for **db1**, **db2**, **db3**. You’ll need them for the Go CLI later.

---

## Step 2: Align Ansible Inventory With Terraform

Use **one** of these.

**Option A — Static inventory (simplest)**  
Edit `ansible/inventory.ini` and set `ansible_host` for each host to the IPs from Terraform (without `/24`). Example if Terraform gave 192.168.0.81–88:

```ini
[k8s_master]
k8s-master ansible_host=192.168.0.81 ansible_user=root az=az1

[k8s_workers]
k8s-worker1 ansible_host=192.168.0.82 ansible_user=root az=az1
k8s-worker2 ansible_host=192.168.0.83 ansible_user=root az=az2
# ... update ci_cd, observability, db1, db2, db3
```

**Option B — Dynamic inventory**  
From project root:

```bash
cd /path/to/proxmox-private-cloud
ansible-inventory -i python/dynamic_inventry.py --list
```

If that prints JSON with your hosts, use `-i python/dynamic_inventry.py` in the playbook commands below. The script must be run from the repo root so it can call `terraform output` from the `terraform/` directory.

---

## Step 3: Install Ansible Collections

From project root:

```bash
ansible-galaxy collection install community.docker community.postgresql
```

---

## Step 4: Run Ansible Playbooks in Order

All commands from **project root** unless noted. Replace `INVENTORY` with either:
- `-i ansible/inventory.ini`, or  
- `-i python/dynamic_inventry.py`

**4.1 — Base OS and Docker (all hosts)**  
```bash
ansible-playbook -i INVENTORY ansible/playbooks/01-setup.yml
```

**4.2 — Kubernetes (two-phase: master first, then workers)**  

- Run on **master** only first:
  ```bash
  ansible-playbook -i INVENTORY ansible/playbooks/02-k8s.yml --limit k8s_master
  ```

- SSH to the K8s master (or use `ansible k8s_master -i INVENTORY -m shell -a "kubeadm token create --print-join-command"`) and get the join command:
  ```bash
  ssh root@<K8S_MASTER_IP> "kubeadm token create --print-join-command"
  ```
  Example output:  
  `kubeadm join 192.168.0.81:6443 --token abc123.xxx --discovery-token-ca-cert-hash sha256:yyyy`

- Put the token and hash into Ansible. Edit `ansible/group_vars/k8s.yml` (or use host vars) and set:
  ```yaml
  k8s_master_host: "192.168.0.81"   # your master IP
  k8s_join_token: "abc123.xxx"      # from join command
  k8s_ca_cert_hash: "yyyy"         # the sha256 part only (no sha256: prefix)
  ```

- Run again for **workers** (or all):
  ```bash
  ansible-playbook -i INVENTORY ansible/playbooks/02-k8s.yml --limit k8s_workers
  ```
  Or run without `--limit` to do master + workers in one go (master tasks are idempotent).

**4.3 — CI/CD (GitLab, SonarQube)**  
```bash
ansible-playbook -i INVENTORY ansible/playbooks/03-ci-cd.yml
```

**4.4 — Observability (Prometheus, Grafana, etc.)**  
```bash
ansible-playbook -i INVENTORY ansible/playbooks/04-observability.yml
```

**4.5 — Databases (PostgreSQL replication)**  
```bash
ansible-playbook -i INVENTORY ansible/playbooks/05-databases.yml
```

---

## Step 5: Optional — Python Replication Check

From project root:

```bash
pip install psycopg2-binary
# If your DB IPs differ, set env:
# export PRIMARY=192.168.0.86 REPLICAS=192.168.0.87,192.168.0.88
python3 python/check_db_replication.py
```

---

## Step 6: Optional — Go CLI (LXC / DB management)

1. Open `go/cmd/main.go` and set `dbLXCIDs` to the real Proxmox CT IDs (from `pct list`):
   ```go
   var dbLXCIDs = map[string]string{
       "db1": "101",  // replace with actual CT ID
       "db2": "102",
       "db3": "103",
   }
   ```

2. Build and run from project root:
   ```bash
   go build -o lab ./go/cmd/main.go
   ./lab db status
   ./lab replication check
   ```

---

## Step 7: Optional — ArgoCD / GitOps (after K8s works)

1. Install ArgoCD on the cluster (see `gitops/cluster/argocd/` and ArgoCD docs).
2. Edit `gitops/cluster/argocd/application-root.yaml`: set `spec.source.repoURL` to your Git repo.
3. Apply the Application so ArgoCD syncs from `gitops/`.

---

## Quick Reference — Full Run (single-bridge, static inventory)

```bash
# 1. Terraform
cd terraform
source env.local   # or use terraform.tfvars
terraform init && terraform apply

# 2. Update ansible/inventory.ini with terraform output IPs, then from repo root:
ansible-galaxy collection install community.docker community.postgresql

ansible-playbook -i ansible/inventory.ini ansible/playbooks/01-setup.yml
ansible-playbook -i ansible/inventory.ini ansible/playbooks/02-k8s.yml --limit k8s_master
# Get join token from master, set k8s_join_token + k8s_ca_cert_hash in group_vars/k8s.yml
ansible-playbook -i ansible/inventory.ini ansible/playbooks/02-k8s.yml --limit k8s_workers
ansible-playbook -i ansible/inventory.ini ansible/playbooks/03-ci-cd.yml
ansible-playbook -i ansible/inventory.ini ansible/playbooks/04-observability.yml
ansible-playbook -i ansible/inventory.ini ansible/playbooks/05-databases.yml
```

---

## Troubleshooting

| Issue | What to do |
|-------|------------|
| **Terraform: no route to host / connection refused** | See [Proxmox unreachable](#proxmox-unreachable-no-route-to-host) below. |
| Terraform: auth failed | Check `pm_api_url`, token (e.g. `root@pam!terraform`) or `pm_user` / `pm_password`. |
| Terraform: template not found | Upload the Ubuntu template in Proxmox; set `ubuntu_template` in vars. |
| Terraform: bridge doesn’t exist | Use `use_multi_az = false` and vmbr0, or create vmbr10/11/12. |
| Ansible: unreachable | Fix `ansible_host` in inventory; ensure SSH (e.g. `ssh root@<ip>`). |
| 02-k8s workers fail | Set `k8s_join_token` and `k8s_ca_cert_hash` in `group_vars/k8s.yml` after master init. |
| 05-databases fails | Ensure **`ansible_host`** for **db1–db3** matches Terraform; **UFW** allows **`postgres_replication_cidr`**; check **`journalctl -u etcd`** / **`journalctl -u patroni`**. |

For more detail, see **DEPLOYMENT_CHECKLIST.md**.

### Proxmox unreachable (no route to host)

If you see `dial tcp 192.168.0.108:8006: connect: no route to host` (or connection refused):

0. **Browser works but curl/Terraform doesn’t**  
   If the URL works in a browser but `curl -k https://192.168.0.108:8006/api2/json/version` fails from the terminal on the same machine, the browser and the terminal are using different networks. Check: (a) Was the browser on a different device (e.g. desktop on same LAN)? If yes, run Terraform from that device or fix your Mac’s route to Proxmox. (b) Is the browser using a proxy (System Settings → Network → Proxies)? If yes, either configure Terraform/curl to use the same proxy or test from a context without the proxy. (c) Try `curl -v -k https://192.168.0.108:8006/...` to see whether the failure is “connection refused” or “no route to host”.

1. **Confirm the Proxmox host is on and reachable**  
   From the same machine where you run Terraform:  
   `ping 192.168.0.108`  
   If ping fails, fix network/VPN so your workstation can reach that IP.

2. **Confirm the IP is correct**  
   `pm_api_url` (or `TF_VAR_pm_api_url`) must use the Proxmox server’s real IP or hostname. Check the Proxmox node’s IP (e.g. on the Proxmox console or your router).

3. **Confirm port 8006 is open**  
   - On the Proxmox host: `ss -tlnp | grep 8006` or `netstat -tlnp | grep 8006`.  
   - From your workstation: `nc -zv 192.168.0.108 8006` or `curl -k https://192.168.0.108:8006/api2/json/version`.  
   If this fails, open port 8006 in the Proxmox firewall (Datacenter → firewall) or host firewall (e.g. `iptables`/`nftables`/`ufw`).

4. **Same network or routing**  
   Your Mac/workstation must have a route to 192.168.0.108 (same subnet, or router forwarding). If Proxmox is on another VLAN or VPN, fix routing or run Terraform from a host that can reach 192.168.0.108.

5. **Browser works, curl/Terraform doesn’t**  
   If the URL works in a browser but `curl` fails from the terminal on the same Mac, the browser and the terminal are using different network paths. Run Terraform from the same device and network where the browser worked (e.g. desktop on same LAN as Proxmox), or fix your Mac’s route to 192.168.0.108. If the browser uses a proxy, configure it for curl/Terraform or test without the proxy.

6. **`nc` connects but `curl` gets “No route to host”**  
   Often IPv6: curl (and Terraform’s Go code) may try IPv6 first and fail. Test: `curl -4 -k https://192.168.0.108:8006/api2/json/version`. If that works, force Terraform to use IPv4 by pointing `pm_api_url` at a hostname that resolves only to IPv4. On your Mac, add to `/etc/hosts`:  
   `192.168.0.108  proxmox.local`  
   Then set `pm_api_url = "https://proxmox.local:8006/api2/json"` (or use `TF_VAR_pm_api_url`). Terraform will resolve `proxmox.local` to 192.168.0.108 and connect over IPv4.

7. **SSH works but Terraform/curl to 8006 get "no route to host"**  
   If `ssh root@192.168.0.108` works but Terraform still fails, something on the Mac is blocking Terraform/curl to port 8006. **Workaround: run Terraform on the Proxmox host** so the API is reached at localhost. From your Mac: copy the terraform dir to the host (`scp -r terraform root@192.168.0.108:/root/`), SSH in, install Terraform on the host, set `pm_api_url = "https://127.0.0.1:8006/api2/json"` in tfvars, and run `terraform plan` / `apply` there. State lives on the Proxmox host unless you use a remote backend.
