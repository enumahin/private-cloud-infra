# Ansible Deployment Guide

This directory contains host configuration and platform service deployment for the Proxmox private cloud lab.

**Team reference — what every playbook and role installs and configures (bit by bit):** [../INSTALLATION_AND_CONFIGURATION_GUIDE.md](../INSTALLATION_AND_CONFIGURATION_GUIDE.md)

## Structure

- `inventory.ini`: static inventory with AZ metadata and host groups
- `inventory/terraform_inventory.py`: dynamic inventory from Terraform outputs (enterprise mode)
- `group_vars/`: group-level configuration for each service domain
- `inventory/group_vars` → symlink to `../group_vars` so **dynamic inventory** loads `group_vars` (Ansible resolves `group_vars` next to the inventory script)
- `roles/`: reusable automation units (K8s, CI/CD, observability, storage, etc.)
- `playbooks/`: ordered execution entry points (`01` through `16`)
- `ansible.cfg`: default inventory, roles path, **`vault_password_file = ./.vault_pass`** (create locally; gitignored), `remote_tmp` for ZFS/NFS-friendly temp files

### Why `gitlab_data_dir` / `prometheus_image` were undefined

If you use `inventory/terraform_inventory.py` without the `inventory/group_vars` symlink, Ansible does not load `ansible/group_vars/*.yml`. The symlink fixes that. Role defaults were also added under `roles/cicd/defaults` and `roles/observability/defaults` as a second line of defense.

## Inventory Model

Core host groups:

- `k8s_master`: Kubernetes control-plane node
- `k8s_workers`: Kubernetes worker nodes
- `ci_cd`: GitLab/SonarQube node
- `observability`: monitoring and platform security tooling node
- `localstack`: LocalStack node
- `databases`: PostgreSQL replication nodes

Capability groups (children of core groups) are used to scope enterprise layers:

- `ingress`, `storage`, `vault_k8s`, `logging`, `keycloak`, `app_deployments`
- `registry_config`, `openstack_integration`
- `dns`, `backups`

## Playbooks

Base platform:

1. `01-setup.yml` - common packages and Docker
2. `02-k8s.yml` - kubeadm/kubelet/kubectl and cluster node prep
3. `03-ci-cd.yml` - CI/CD services
4. `04-observability.yml` - metrics/security observability stack
5. `05-databases.yml` - PostgreSQL replication
6. `06-localstack.yml` - LocalStack service VM

Enterprise layers:

7. `07-ingress.yml` - NGINX ingress controller
8. `08-storage.yml` - Kubernetes persistent storage class
9. `09-vault-k8s.yml` - Vault Kubernetes auth integration
10. `10-backups.yml` - scheduled backups for DB/GitLab/Vault
11. `11-security-hardening.yml` - host hardening (UFW/fail2ban/auditd/SSH)
12. `12-openstack-integration.yml` - OpenStack CLI/config integration
13. `13-app-deployments.yml` - Argo CD and sample app deployment
14. `14-dns.yml` - internal DNS service configuration
15. `15-logging.yml` - centralized logging (Loki/Promtail)
16. `16-registry-config.yml` - GitLab container registry enablement
17. `17-keycloak.yml` - Keycloak (Bitnami Helm chart; OIDC/identity)

## Prerequisites

- Ansible installed on the control machine
- SSH connectivity to all target hosts
- Python on target hosts (for module execution)
- Sudo/root access (`become: true` is used widely)

For Kubernetes-focused roles (`ingress`, `storage`, `vault_k8s`, `logging`, `keycloak`, `app_deployments`):

- kubeconfig available at `/etc/kubernetes/admin.conf` on `k8s_master`
- outbound internet access for Helm chart pulls (or local chart mirror)
- control-plane TCP **6443** reachable from every worker (routing + firewall); the `k8s` role opens **UFW** for **6443** on `k8s_master` when UFW is installed

## Ansible collections

Install collections used by the roles (UFW modules, Docker, Postgres, etc.):

```bash
ansible-galaxy collection install community.general community.docker community.postgresql
```

## Terraform-aligned inventory and variables

- `inventory/terraform_inventory.py` reads `terraform output -json` (set **`TF_DIR`** if Terraform is not at `../terraform`). It sets `ansible_host` for each node and passes **`postgres_primary_ip`** into `all` vars.
- **`group_vars/k8s.yml`** sets **`k8s_master_host`** and **`k8s_apiserver_advertise_address`** from **`k8s-master`’s `ansible_host`** so `kubeadm init` and join commands match Terraform/static inventory (avoids the API being advertised on the wrong NIC).
- **`group_vars/vault_k8s.yml`** sets **`vault_address`** to `http://<observability-vm ansible_host>:8200` (Vault runs in Docker on the observability host). Override if Vault is elsewhere.

## Role notes (quick reference)

| Area | Notes |
|------|--------|
| **k8s** | Join uses a token from the master in the same playbook when possible; **`k8s_apiserver_advertise_address`** + UFW **6443** on the control plane. **Flannel CNI** (`k8s_install_flannel_cni`) so nodes become **Ready** (required for workload scheduling). |
| **ingress / app_deployments / keycloak** | Helm **`--timeout`** (ingress/Argo CD default **45m**, Keycloak **30m**); roles clear **pending-** Helm releases when configured. Optional: **`ingress_helm_extra_args`** to disable ingress admission webhooks in constrained labs. |
| **vault_k8s** | HashiCorp GPG key via **`curl`** + `gpg --dearmor` (avoids broken Python urllib3/`get_url` on some hosts); **`vault_hashicorp_gpg_url`** overridable. |
| **security_hardening** | **`auditd`** is skipped for LXC/OpenVZ guests and omitted on **`databases`** (see `group_vars/databases.yml`). |
| **openstack_integration** | Installs **`python-openstackclient`** with **`PIP_BREAK_SYSTEM_PACKAGES`** and **`--ignore-installed rich`** so pip does not try to remove apt’s **`python3-rich`** (RECORD errors). |

## Application configuration

Ansible behavior is driven by **variables**. The usual layers are:

| Layer | Purpose |
|--------|---------|
| **`roles/<role>/defaults/main.yml`** | Safe defaults; lowest precedence. |
| **`group_vars/<group>.yml`** | Per–Ansible-group settings (e.g. `k8s`, `ci_cd`, `databases`). Applied to every host in that group. |
| **`group_vars/all.yml`** | Defaults for **all** hosts (e.g. `ansible_user`, `timezone`, `common_install_docker`). |
| **`host_vars/<hostname>.yml`** | Overrides for a single machine (optional). |
| **`ansible-vault`**-encrypted files or **`--extra-vars`** | Secrets and one-off overrides (preferred for passwords and API keys). |

**Align IPs and DNS with inventory.** Many `group_vars` files contain **example lab IPs** (e.g. `192.168.10.x` / `192.168.11.x`). If you use **`inventory/terraform_inventory.py`**, set **`ansible_host`** from Terraform outputs and update **`group_vars/dns.yml`**, **`group_vars/storage.yml`** (`storage_nfs_server`), **`group_vars/openstack_integration.yml`**, and any URL that still points at a placeholder so they match your real nodes.

| File (under `group_vars/`) | What it configures |
|----------------------------|-------------------|
| **`all.yml`** | `ansible_user`, `timezone`, Docker on/off globally, `k8s_region`. |
| **`k8s.yml`** | Pod CIDR, kubeadm token TTL, **`k8s_master_host`** / **`k8s_apiserver_advertise_address`** (from `k8s-master` inventory IP). |
| **`ingress.yml`** | Ingress chart namespace; Helm timeouts / extra args. |
| **`storage.yml`** | NFS server and export path for the **StorageClass** (`storage_nfs_server`, `storage_nfs_path`, `storage_class_name`). |
| **`vault_k8s.yml`** | **`vault_address`**, Vault K8s auth path/role/namespace (Vault HTTP API must be reachable from `k8s-master`). |
| **`observability.yml`** | Prometheus, Grafana, Vault **container images** and **host ports** (Docker on `observability`). |
| **`ci_cd.yml`** | GitLab and SonarQube images (**`sonarqube:community`** = current Community Build), **`gitlab_data_dir`**, **`sonarqube_data_dir`** (bind mounts under **`/srv/sonarqube`**). |
| **`databases.yml`** | Postgres version, replication, `security_hardening_packages_audit: []` for LXCs. |
| **`localstack.yml`** | LocalStack image, **`localstack_edge_port`** (default **4566**), data dir; **`security_open_ports`** includes SSH + edge port; **`security_ufw_allow_forward_for_docker`** for published port access. |
| **`dns.yml`** | **`dns_domain`**, static records for GitLab/Grafana/API/registry (edit IPs to match inventory). |
| **`logging.yml`** | Loki Helm release name and namespace. |
| **`keycloak.yml`** | Keycloak admin/DB passwords, **`keycloak_ingress_hostname`** / **`keycloak_ingress_enabled`** (see **`roles/keycloak/defaults/main.yml`**). |
| **`registry_config.yml`** | GitLab registry external URL and port. |
| **`openstack_integration.yml`** | **`openstack_auth_url`**, region, **`openstack_cloud_name`** (matches `clouds.yaml` on `ci-cd`). |
| **`app_deployments.yml`** | Argo CD on/off, sample app, **`app_namespace`**. |
| **`backups.yml`** | Backup roots, retention, what to include. |
| **`security_hardening.yml`** | SSH and UFW-related knobs (see role defaults for the full set). |

For field-by-field behavior of each role, use **[../INSTALLATION_AND_CONFIGURATION_GUIDE.md](../INSTALLATION_AND_CONFIGURATION_GUIDE.md)**.

## Verify and use installed services

Run checks from a machine that can **SSH** to the VMs (your workstation) and, where noted, reach **service ports** on the lab LAN. Replace example IPs with your **`ansible_host`** / Terraform outputs.

| After playbook(s) | Service | How to smoke-test / use |
|-------------------|---------|-------------------------|
| **`01-setup.yml`** | Base OS + Docker | `ansible all -m ping`; on a host with Docker: `docker run --rm hello-world`. |
| **`02-k8s.yml`** | Kubernetes | On `k8s-master`: `sudo kubectl --kubeconfig /etc/kubernetes/admin.conf get nodes -o wide` (expect **Ready**). |
| **`03-ci-cd.yml`** | GitLab / SonarQube | Browser: **`http://<ci-cd ansible_host>`** (or **`https://gitlab.lab.local`** if DNS points to `ci-cd`). SonarQube: **`http://<ci-cd>:9000`**. |
| **`04-observability.yml`** | Prometheus / Grafana / Vault (Docker) | **`http://<observability>:9090`** (Prometheus), **`http://<observability>:3000`** (Grafana), **`http://<observability>:8200`** (Vault UI if enabled in image). |
| **`05-databases.yml`** | PostgreSQL | From `db1`: `sudo -u postgres psql -c 'select 1'`; replication checks per `postgres_replication` role docs. |
| **`06-localstack.yml`** | LocalStack | Role sets **`ACTIVATE_PRO=0`** for the unified image (no token); optional **`localstack_auth_token`** in **`group_vars`** / Vault. After changing env, recreate the container (`docker rm -f localstack`) and re-run. `curl http://<localstack>:4566/_localstack/health`. AWS CLI: `aws --endpoint-url=http://<localstack>:4566 s3 ls`. |
| **`07-ingress.yml`** | ingress-nginx | `kubectl -n ingress-nginx get pods`; no external URL until you add an **Ingress** resource. |
| **`08-storage.yml`** | NFS **StorageClass** | `kubectl get sc`; create a PVC using **`storage_class_name`** from **`group_vars/storage.yml`**. |
| **`09-vault-k8s.yml`** | Vault **CLI** + K8s auth | On `k8s-master`: `VAULT_ADDR=<vault_address> vault status`; K8s auth configured for workloads to authenticate (see role). |
| **`10-backups.yml`** | cron backups | Inspect scripts under backup root from **`group_vars/backups.yml`**; review **`cron`** on target hosts. |
| **`11-security-hardening.yml`** | UFW / fail2ban / SSH | `sudo ufw status`; `sudo fail2ban-client status`; confirm you still have SSH before closing the session. |
| **`12-openstack-integration.yml`** | OpenStack CLI | On **`ci-cd`**: `openstack --os-cloud lab-openstack catalog list` (cloud name from **`group_vars/openstack_integration.yml`**; set credentials in **`/root/.config/openstack/clouds.yaml`**). |
| **`13-app-deployments.yml`** | Argo CD + demo app | `kubectl -n argocd get pods`; Argo CD UI is usually exposed via **LoadBalancer** or **port-forward**: `kubectl -n argocd port-forward svc/argocd-server 8080:443` then open **`https://localhost:8080`**. Demo: **`kubectl -n apps get pods`**. |
| **`14-dns.yml`** | Internal DNS | From a client using that DNS server: `dig gitlab.lab.local @<dns host>` (records from **`group_vars/dns.yml`**). |
| **`15-logging.yml`** | Loki / Promtail | `kubectl -n logging get pods`; query Loki via Grafana or HTTP API (chart-specific). |
| **`16-registry-config.yml`** | GitLab registry | Push/pull images to **`registry.lab.local:5050`** (or values in **`group_vars/registry_config.yml`**) once DNS and GitLab agree. |
| **`17-keycloak.yml`** | Keycloak | `kubectl -n keycloak get pods,svc`; UI: **`kubectl -n keycloak port-forward service/keycloak 8080:80`** (adjust service name from **`get svc`** if different). Ingress: **`keycloak_ingress_enabled`**, **`keycloak_ingress_hostname`**, and **`07-ingress.yml`**. Login: **`keycloak_admin_user`** / **`keycloak_admin_password`** (see **`group_vars/keycloak.yml`** / role defaults). |

**Idempotent re-runs:** Most playbooks are safe to run again; Kubernetes and Helm roles upgrade or no-op. For Helm, if a release is stuck, see the **ingress** / **app_deployments** role notes (pending release cleanup, timeouts).

## Service notes

Operational details that do not fit the tables above.

### Keycloak (`17-keycloak.yml`)

- Run **`08-storage.yml`** first so the cluster has a **default StorageClass**; the Bitnami chart provisions **PostgreSQL** with PVCs that need storage.
- Set **`keycloak_admin_password`**, **`keycloak_postgres_admin_password`**, and **`keycloak_postgres_password`** via **Ansible Vault** or encrypted vars — not committed plaintext in **`group_vars`** (see **`ansible.cfg`** **`vault_password_file`**).
- For a **stable hostname** and **HTTPS**, set **`keycloak_ingress_enabled`**, **`keycloak_ingress_hostname`**, run **`07-ingress.yml`** so **ingress-nginx** exists, point DNS at your ingress endpoint, then add TLS (chart values, **cert-manager** annotations on the Ingress, or your controller’s mechanism).

## Usage

Run with static inventory (`inventory.ini`):

```bash
ANSIBLE_ROLES_PATH=./roles ansible-playbook -i inventory.ini playbooks/01-setup.yml
```

Run with Terraform-backed dynamic inventory (recommended):

```bash
ANSIBLE_ROLES_PATH=./roles ansible-playbook -i inventory/terraform_inventory.py playbooks/01-setup.yml
```

Note: dynamic inventory requires a populated Terraform state. If `terraform output -json` returns `{}`, run `terraform apply` first (or use `inventory.ini` temporarily).

If Terraform is not under `../terraform`, set:

```bash
TF_DIR=/absolute/path/to/terraform ansible-inventory -i inventory/terraform_inventory.py --list
```

With `ansible.cfg` in this directory, you can also run without `-i` and `ANSIBLE_ROLES_PATH` overrides:

```bash
ansible-playbook playbooks/01-setup.yml
```

Run full sequence manually ( **`sort -V`** keeps `09` before `10`; do not rely on raw glob order):

```bash
while IFS= read -r p; do
  ANSIBLE_ROLES_PATH=./roles ansible-playbook -i inventory/terraform_inventory.py "$p"
done < <(ls playbooks/*.yml | LC_ALL=C sort -V)
```

Syntax-check all playbooks:

```bash
ANSIBLE_ROLES_PATH=./roles bash -lc 'for p in playbooks/*.yml; do ansible-playbook -i inventory/terraform_inventory.py "$p" --syntax-check || exit 1; done'
```

## Important Variables To Review Before First Run

- `group_vars/storage.yml`
  - `storage_nfs_server`
  - `storage_nfs_path`
- `group_vars/openstack_integration.yml`
  - OpenStack endpoint/region (currently `https://192.168.11.181/v3`)
  - provide credentials via vars/vault
- `group_vars/registry_config.yml`
  - registry URL and port
- `group_vars/dns.yml`
  - internal DNS host records
- `group_vars/backups.yml`
  - retention and backup path sizing

## Security Notes

- Do not store production secrets in plain text under `group_vars/`.
- Use `ansible-vault` for credentials (OpenStack password, GitLab secrets, DB secrets).
- Validate hardening changes (`11-security-hardening.yml`) against your SSH access policy before broad rollout.

## Suggested Execution Order

For a fresh environment:

1. `01` -> `06`
2. `07` ingress
3. `08` storage
4. `16` registry config
5. `17` keycloak (after ingress; StorageClass recommended before first install — **`08`**)
6. `09` vault-k8s
7. `14` dns
8. `15` logging
9. `10` backups
10. `11` security hardening
11. `13` app deployments
12. `12` openstack integration

