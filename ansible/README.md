# Ansible Deployment Guide

This directory contains host configuration and platform service deployment for the Proxmox private cloud lab.

**Team reference — what every playbook and role installs and configures (bit by bit):** [../INSTALLATION_AND_CONFIGURATION_GUIDE.md](../INSTALLATION_AND_CONFIGURATION_GUIDE.md)

## Structure

- `inventory.ini`: static inventory with AZ metadata and host groups
- `inventory/terraform_inventory.py`: dynamic inventory from Terraform outputs (enterprise mode)
- `group_vars/`: group-level configuration for each service domain
- `inventory/group_vars` → symlink to `../group_vars` so **dynamic inventory** loads `group_vars` (Ansible resolves `group_vars` next to the inventory script)
- `roles/`: reusable automation units (K8s, CI/CD, observability, storage, etc.)
- `playbooks/`: ordered execution entry points (`01` through `23`; **see [Safest run order](#safest-run-order)** — numeric sort alone is not safe)
- `ansible.cfg`: default inventory, roles path, `remote_tmp` for ZFS/NFS-friendly temp files.

### Secrets (`group_vars/*_secrets.yml` and Ansible Vault)

Sensitive values are **not** kept as plaintext in the main `group_vars/<group>.yml` files. The pattern (same idea as LocalStack) is:

1. **`group_vars/<group>_secrets.yml`** — defines variables referenced from the regular group file, often named **`vault_*`** (e.g. `vault_localstack_auth_token` in **`group_vars/localstack_secrets.yml`**, used from **`group_vars/localstack.yml`**).
2. **Encrypt** that secrets file with Ansible Vault before committing: `ansible-vault encrypt group_vars/localstack_secrets.yml` (or `create` / `edit`). The repo may hold **ciphertext** only.
3. **Unlock when running playbooks** — Ansible must be able to decrypt those files: set **`ANSIBLE_VAULT_PASSWORD_FILE`** to a root-only password file (e.g. `~/.ansible/vault_pass`, mode **600**), or pass **`--ask-vault-pass`**. We do **not** point **`vault_password_file`** at **`./.vault_pass`** in **`ansible.cfg`**, so missing local files do not abort runs that do not need Vault; plays that load vaulted **`group_vars`** still require one of the two unlock methods above.

### Why `gitlab_data_dir` / `prometheus_image` were undefined

If you use `inventory/terraform_inventory.py` without the `inventory/group_vars` symlink, Ansible does not load `ansible/group_vars/*.yml`. The symlink fixes that. Role defaults were also added under `roles/cicd/defaults` and `roles/observability/defaults` as a second line of defense.

## Inventory Model

Core host groups:

- `k8s_master`: Kubernetes control-plane node
- `k8s_workers`: Kubernetes worker nodes
- `ci_cd`: GitLab/SonarQube node
- `observability`: optional Docker stack host (disabled by default; prefer GitOps in-cluster obs)
- `localstack`: LocalStack node
- `databases`: PostgreSQL HA nodes (etcd + Patroni + HAProxy on db1–db3)
- `loadbalancer`: optional LXC (**`db-lb`**) with front HAProxy to the DB tier first (Terraform **`lb_ip`**; extend role for more services later)

Capability groups (children of core groups) are used to scope enterprise layers:

- `ingress`, `storage`, `vault_k8s`, `logging`, `keycloak`, `app_deployments`
- `registry_config`, `openstack_integration`
- `dns`, `backups`

## Playbooks

Base platform:

1. `01-setup.yml` - common packages and Docker
2. `02-k8s.yml` - kubeadm/kubelet/kubectl and cluster node prep
3. `03-ci-cd.yml` - CI/CD services
4. `04-observability.yml` - **observability VM** (Grafana, Prometheus, Loki, Tempo via Docker Compose) **+ in-cluster Alloy collectors** (`k8s_monitoring`); see [../OBSERVABILITY.md](../OBSERVABILITY.md)
5. `05-databases.yml` - PostgreSQL HA (etcd + Patroni + HAProxy)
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
18. `18-loadbalancer.yml` - HAProxy LXC in front of db1–db3 (`terraform` module **`lb`**)
19. `19-app-postgres-bootstrap.yml` - app DBs/users on Patroni (**default:** **`lb_ip`:`postgres_apps_lb_port`** through **`18-loadbalancer.yml`**; set **`postgres_apps_bootstrap_use_lb_vip: false`** to use only the first DB node’s **`:5000`**.)
20. `20-cloudflared.yml` - Cloudflare Tunnel on **Proxmox**: ordered route list **`cloudflared_ingress`** + `/etc/hosts` entries in **`group_vars/proxmox.yml`** (mirrors the live tunnel; dry-run with `--check --diff` first)
21. `23-nfs-server.yml` - NFS export **`/srv/nfs/k8s`** on the **Proxmox** host for the `nfs-client` StorageClass (run before `08-storage.yml`)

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
- **`group_vars/vault_k8s.yml`** sets **`vault_address`** to in-cluster Vault (`http://vault.vault.svc.cluster.local:8200`). Override if Vault is elsewhere (or enable `create_observability_vm` and point at that host:8200).

## Role notes (quick reference)

| Area | Notes |
|------|--------|
| **k8s** | Join uses a token from the master in the same playbook when possible; **`k8s_apiserver_advertise_address`** + UFW **6443** on the control plane. **Flannel CNI** (`k8s_install_flannel_cni`) so nodes become **Ready** (required for workload scheduling). Packages pinned to **`k8s_package_version`** and held; **`nfs-common`** installed on every node. **Add one worker** to a live cluster with `--limit <worker>` + `-e k8s_join_token=… k8s_ca_cert_hash=…` (see [../DEPLOYMENT_CHECKLIST.md](../DEPLOYMENT_CHECKLIST.md) Step 4) so the master play (kubelet restart, Flannel `latest`) does not run. |
| **cloudflared** | Config is rendered from **`cloudflared_ingress`** (order matters, catch-all appended). New hostname: add the entry, `cloudflared tunnel route dns <tunnel-id> <host>` once on PVE, then `20-cloudflared.yml --limit server --check --diff` — only your lines may change — and apply (restarts cloudflared for a few seconds). |
| **observability / k8s_monitoring** | Pinned images/chart; config changes restart only the affected container; Grafana admin password generated on the VM. Tempo stays on **2.10.x** (3.x config differs). |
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

**Align IPs and DNS with inventory.** Defaults use **`192.168.1.80–87`**. If you use **`inventory/terraform_inventory.py`**, `ansible_host` comes from Terraform outputs; keep **`group_vars/dns.yml`**, **`group_vars/storage.yml`**, and related URLs in sync.

| File (under `group_vars/`) | What it configures |
|----------------------------|-------------------|
| **`all.yml`** | `ansible_user`, `timezone`, Docker on/off globally, `k8s_region`. |
| **`k8s.yml`** | Pod CIDR, kubeadm token TTL, **`k8s_master_host`** / **`k8s_apiserver_advertise_address`** (from `k8s-master` inventory IP).; **`k8s_package_version`** (exact, held kubelet/kubeadm/kubectl — keep equal to the control plane). |
| **`ingress.yml`** | Ingress chart namespace; Helm timeouts / extra args. |
| **`storage.yml`** | NFS server and export path for the **StorageClass** (`storage_nfs_server`, `storage_nfs_path`, `storage_class_name`). |
| **`vault_k8s.yml`** | **`vault_address`**, Vault K8s auth path/role/namespace (Vault HTTP API must be reachable from `k8s-master`). |
| **`observability.yml`** | Extra LAN scrape jobs (**Patroni** `:8008/metrics`) and grafana.com dashboards; images, ports, retention in **`roles/observability/defaults`**. Cluster side: **`roles/k8s_monitoring/defaults`**. |
| **`ci_cd.yml`** | GitLab images and data dirs; **`run_sonarqube: false`** (SonarQube moved to 192.168.1.64); **`gitlab_external_url`** / **`sonarqube_server_base_url`** (`*.alienworkspace.dev`). Tunnel vars live in **`group_vars/proxmox.yml`**. |
| **`proxmox.yml`** | Cloudflare Tunnel on bare-metal PVE: **`cloudflared_tunnel_id`** (live tunnel `152acb64…`), **`cloudflared_ingress`** (ordered `{hostname, service, origin_request}` list → `/etc/cloudflared/config.yml`), **`cloudflared_hosts_entries`** (`/etc/hosts` lines for `*.lab.local` / `*.zhenus.local` origins). |
| **`databases.yml`** | Postgres version; Patroni/etcd/HAProxy; `security_hardening_packages_audit: []` for LXCs. |
| **`localstack.yml`** | LocalStack image, **`localstack_edge_port`** (default **4566**), data dir; **`security_open_ports`** includes SSH + edge port; **`security_ufw_allow_forward_for_docker`** for published port access. |
| **`dns.yml`** | **`dns_domain`**, static records for GitLab/Grafana/API/registry (edit IPs to match inventory). |
| **`logging.yml`** | Loki Helm release name and namespace. |
| **`keycloak.yml`** | Keycloak admin/DB passwords, **`keycloak_ingress_hostname`** / **`keycloak_ingress_enabled`** (see **`roles/keycloak/defaults/main.yml`**). |
| **`registry_config.yml`** | GitLab registry external URL and port. |
| **`openstack_integration.yml`** | **`openstack_auth_url`**, region, **`openstack_cloud_name`** (matches `clouds.yaml` on `ci-cd`). |
| **`app_deployments.yml`** | Argo CD on/off, **`argocd_ingress_*`**, sample app, **`app_namespace`**. |
| **`backups.yml`** | Backup roots, retention, what to include. |
| **`security_hardening.yml`** | SSH and UFW-related knobs (see role defaults for the full set). |
| **`loadbalancer.yml`** | Front HAProxy only on **`db-lb`**; **`lb_listen_port`** / **`lb_ufw_client_cidr`**. |

For field-by-field behavior of each role, use **[../INSTALLATION_AND_CONFIGURATION_GUIDE.md](../INSTALLATION_AND_CONFIGURATION_GUIDE.md)**.

## Verify and use installed services

Run checks from a machine that can **SSH** to the VMs (your workstation) and, where noted, reach **service ports** on the lab LAN. Replace example IPs with your **`ansible_host`** / Terraform outputs.

| After playbook(s) | Service | How to smoke-test / use |
|-------------------|---------|-------------------------|
| **`01-setup.yml`** | Base OS + Docker | `ansible all -m ping`; on a host with Docker: `docker run --rm hello-world`. |
| **`02-k8s.yml`** | Kubernetes | On `k8s-master`: `sudo kubectl --kubeconfig /etc/kubernetes/admin.conf get nodes -o wide` (expect **Ready**). |
| **`03-ci-cd.yml`** | GitLab / SonarQube | **`https://gitlab.alienworkspace.dev`**, **`https://sonar.alienworkspace.dev`** (Cloudflare Tunnel after **`20-cloudflared.yml`**). LAN: **`http://<ci-cd>`** / **`:9000`**. |
| **`04-observability.yml`** | Grafana / Prometheus / Loki / Tempo (VM) + Alloy (cluster) | **`https://grafana.alienworkspace.dev`** (admin password: `sudo cat /opt/observability/secrets/grafana-admin-password` on the VM); `kubectl -n monitoring get pods`; on the VM `cd /opt/observability && sudo docker compose ps`. Details: [../OBSERVABILITY.md](../OBSERVABILITY.md). |
| **`05-databases.yml`** | PostgreSQL HA | Any DB node: `PGPASSWORD=… psql -h 127.0.0.1 -p 5000 -U postgres -c 'select 1'` (HAProxy → current primary); `sudo -u postgres /opt/patroni/venv/bin/patronictl -c /etc/patroni/patroni.yml list`. |
| **`06-localstack.yml`** | LocalStack | Role sets **`ACTIVATE_PRO=0`** for the unified image (no token); optional **`localstack_auth_token`** in **`group_vars`** / Vault. After changing env, recreate the container (`docker rm -f localstack`) and re-run. `curl http://<localstack>:4566/_localstack/health`. AWS CLI: `aws --endpoint-url=http://<localstack>:4566 s3 ls`. |
| **`07-ingress.yml`** | ingress-nginx | `kubectl -n ingress-nginx get pods`; no external URL until you add an **Ingress** resource. |
| **`08-storage.yml`** | NFS **StorageClass** | `kubectl get sc`; create a PVC using **`storage_class_name`** from **`group_vars/storage.yml`**. |
| **`09-vault-k8s.yml`** | Vault **CLI** + K8s auth | On `k8s-master`: `VAULT_ADDR=<vault_address> vault status`; K8s auth configured for workloads to authenticate (see role). |
| **`10-backups.yml`** | cron backups | Inspect scripts under backup root from **`group_vars/backups.yml`**; review **`cron`** on target hosts. |
| **`11-security-hardening.yml`** | UFW / fail2ban / SSH | `sudo ufw status`; `sudo fail2ban-client status`; confirm you still have SSH before closing the session. |
| **`12-openstack-integration.yml`** | OpenStack CLI | On **`ci-cd`**: `openstack --os-cloud lab-openstack catalog list` (cloud name from **`group_vars/openstack_integration.yml`**; set credentials in **`/root/.config/openstack/clouds.yaml`**). |
| **`13-app-deployments.yml`** | Argo CD + demo app | Run **`07-ingress.yml`** first. UI: **`https://argocd.alienworkspace.dev`** (see **`group_vars/app_deployments.yml`**). Verify: `kubectl -n argocd get pods,ingress`. |
| **`14-dns.yml`** | Internal DNS | From a client using that DNS server: `dig gitlab.lab.local @<dns host>` (records from **`group_vars/dns.yml`**). |
| **`15-logging.yml`** | Loki / Promtail | `kubectl -n logging get pods`; query Loki via Grafana or HTTP API (chart-specific). |
| **`16-registry-config.yml`** | GitLab registry | **`https://gitlab-registory.alienworkspace.dev`** (values in **`group_vars/registry_config.yml`**). |
| **`17-keycloak.yml`** | Keycloak | `kubectl -n keycloak get pods,svc`; UI: **`kubectl -n keycloak port-forward service/keycloak 8080:80`** (adjust service name from **`get svc`** if different). Ingress: **`keycloak_ingress_enabled`**, **`keycloak_ingress_hostname`**, and **`07-ingress.yml`**. Login: **`keycloak_admin_user`** / **`keycloak_admin_password`** (see **`group_vars/keycloak.yml`** / role defaults). |
| **`18-loadbalancer.yml`** | DB front HAProxy | After **`05-databases.yml`** and **`terraform apply`** (module **`lb`**): `psql -h <lb_ip> -p 5000 …` (Terraform **`lb_ip`**); **`group_vars/loadbalancer.yml`** for **`lb_ufw_client_cidr`**. |
| **`19-app-postgres-bootstrap.yml`** | App DB bootstrap | Creates DBs/users/extensions on Patroni (Keycloak, GitLab, Sonar, Grafana); default connect **lb_ip:5000**. Then **`03-ci-cd.yml`**, **`04-observability.yml`**, **`17-keycloak.yml`**. **`apps_postgres_via_lb`** in **`group_vars/all.yml`**. |
| **`20-cloudflared.yml`** | Cloudflare Tunnel | On **Proxmox**: set **`cloudflared_tunnel_id`** in **`group_vars/proxmox.yml`**; credentials at **`~/.cloudflared/<id>.json`**. Public: GitLab, registry, Sonar, **`server.alienworkspace.dev`** (PVE :8006), Argo CD (in-cluster). |
| **`23-nfs-server.yml`** | NFS on Proxmox | `showmount -e 192.168.1.108`; after `08-storage.yml` a PVC with `storageClassName: nfs-client` binds. |

**Idempotent re-runs:** Most playbooks are safe to run again; Kubernetes and Helm roles upgrade or no-op. For Helm, if a release is stuck, see the **ingress** / **app_deployments** role notes (pending release cleanup, timeouts).

## Service notes

Operational details that do not fit the tables above.

### Patroni / `05-databases.yml` (pre-deployment checks)

Use this before **`05-databases.yml`** on a new lab or after changing networks:

| Concern | What we do / what you should verify |
|--------|-------------------------------------|
| **Postgres readiness check** | **`wait_for`** runs **on each DB host** against **`127.0.0.1:5432`** (delegated), so the **Ansible controller does not need** direct access to **:5432** on the nodes. |
| **Distro `postgresql` vs Patroni** | The role **masks** **`postgresql`** and **asserts** `systemctl is-enabled postgresql` prints **`masked`**. If the play fails here, SSH in and inspect **`systemctl status postgresql`** / **`patroni`**. |
| **Secrets** | **`patroni.yml`** is **`no_log`** on deploy; file mode **`0640`**. For production, store **`patroni_postgres_superuser_password`** and **`postgres_replication_password`** in **Ansible Vault** (or **`ansible-vault encrypt`** for `group_vars/databases.yml`). |
| **Destructive purge** | **`patroni_purge_data`** only runs when **`patroni_purge_data_confirm: true`** as well (both must be set). |
| **PostgreSQL 16 + GitLab** | **`postgres_version`** defaults to **16** so **GitLab CE** (**`gitlab/gitlab-ce:latest`**) with **`apps_postgres_via_lb`** meets [GitLab’s DB requirement](https://docs.gitlab.com/ee/install/requirements.html#database) (**PostgreSQL ≥ 16**). |
| **Ubuntu 22.04 (jammy) DB nodes** | **`patroni_ha`** adds the **PostgreSQL PGDG** APT repo when **`postgres_version >= 15`** so **`postgresql-16`** installs (jammy’s default repos only ship older majors). **Ubuntu 24.04+** can use **`postgresql-16`** from Ubuntu without PGDG. |
| **Upgrading 14 → 16 on Patroni** | Bumping **`postgres_version`** alone does **not** upgrade existing data directories. For a lab: set both purge flags, re-run **`05-databases.yml`**, then **`19-app-postgres-bootstrap.yml`** and **`03-ci-cd.yml`**. Production clusters need a proper PostgreSQL major upgrade or migration. |
| **UFW / playbook order** | **`patroni_ha`** opens **UFW** for etcd/Patroni/Postgres/HAProxy **before** etcd/Patroni start. Prefer **`05-databases.yml`** before **`11-security-hardening.yml`** on first build; if hardening ran first, re-run **`05`** or add rules manually. |
| **etcd systemd** | Unit uses **`Type=simple`** (not **`notify`**) so the GitHub **etcd** tarball starts reliably under **`User=etcd`**. **`meta: flush_handlers`** runs after deploying **`/etc/etcd/etcd.env`** and the unit so **`Restart etcd`** applies **before** **`wait_for :2379`** (otherwise handlers could run too late). Waits use each host’s **`ansible_host`** (not **`127.0.0.1`**). On failure, the play prints **`journalctl -u etcd`**. Stale **`/var/lib/etcd`** can block startup — use purge flags or wipe the dir on a lab rebuild. |

**Smoke test after `05`:** from a DB node, **`psql -h 127.0.0.1 -p 5000 -U postgres`** (or **`sudo -u postgres /opt/patroni/venv/bin/patronictl -c /etc/patroni/patroni.yml list`** — not **`apt install patroni`**; the role uses a venv under **`/opt/patroni/venv`**).

### Application databases vs local disk

With **`apps_postgres_via_lb: true`** (**`group_vars/all.yml`**), apps use **Patroni through the DB load balancer** (**`lb_ip`:`postgres_apps_lb_port`**, default **5000**): **Keycloak**, **GitLab** Omnibus, **SonarQube** JDBC, **Grafana** (**`GF_DATABASE_*`**). The outer HAProxy round-robins to **db1–db3**; each node’s **Patroni HAProxy** on **5000** only forwards to the **current primary** (HTTP **`/primary`** health check), so writes are not sent to replicas. **Dependency order:** **`05-databases.yml`** → **`18-loadbalancer.yml`** → **`19-app-postgres-bootstrap.yml`** → app plays (**`03-ci-cd.yml`**, **`04-observability.yml`**, **`17-keycloak.yml`**). Terraform inventory injects **`lb_ip`**; with static **`inventory.ini`**, set **`lb_ip`** to the **db-lb** VIP. Set **`gitlab_external_db_use_single_patroni_haproxy: true`** in **`group_vars/ci_cd.yml`** only if you want GitLab to bypass the VIP and use the first **`databases`** host **:5000** directly.

**Not PostgreSQL:** the observability VM keeps **Prometheus**, **Loki**, **Tempo** and **Grafana** data in Docker volumes (`observability_*-data`); Grafana uses its own SQLite DB there (no Patroni dependency). **LocalStack** persists **`localstack_data_dir`** (default **`/srv/localstack`**) when enabled.

**Kubernetes logging:** **`15-logging.yml`** (loki-stack + promtail in namespace `logging`) is **superseded** by **`04-observability.yml`** (Alloy → Loki on the observability VM) and can be retired.

**GitLab Postgres (choose one):** Set **`gitlab_use_external_postgresql`** in **`group_vars/ci_cd.yml`**. **`true`** (role default follows **`apps_postgres_via_lb`**) uses Patroni via **`lb_ip:5000`** and **`19-app-postgres-bootstrap.yml`**. **`false`** uses **Omnibus bundled PostgreSQL** inside the container; data persists on the host under **`gitlab_data_dir/data/postgresql`** (e.g. **`/srv/gitlab/data/postgresql`**). Volume mounts are unchanged: **`gitlab_data_dir`** subdirs **`config`**, **`logs`**, **`data`** → **`/etc/gitlab`**, **`/var/log/gitlab`**, **`/var/opt/gitlab`**.

**GitLab external Postgres:** **`19-app-postgres-bootstrap.yml`** creates **`gitlabhq_production`** (one logical DB). **GitLab 17+** needs **`main:`** and **`ci:`** in **`database.yml`**; Omnibus keeps **`ci`** enabled so **CI** shares **main**’s DSN (**`db_database_tasks`** off for **CI**). **`gitlab_rails['db_load_balancing'] = { 'hosts' => [] }`**. By default **`gitlab_rails['db_host']`** is **`lb_ip`** (same VIP as SonarQube). Ensure **`patroni_firewall_cidr`** allows **ci-cd → db-lb → :5000**. The **`cicd`** role runs **`gitlab-rake db:migrate`** with **retries** (**`InitSchema`** can take **30+ minutes**). If **`db:migrate`** still reports **`PG::ReadOnlySqlTransaction`**, set **`gitlab_external_db_use_single_patroni_haproxy: true`** so GitLab uses only the first **`databases`** host **:5000**, and verify Patroni/HAProxy on all DB nodes. Separate **CI** DB server: [Configure GitLab DB settings](https://docs.gitlab.com/ee/install/installation.html#configure-gitlab-db-settings). Maintenance: [GitLab rake tasks](https://docs.gitlab.com/administration/raketasks/maintenance/).

**Reconfigure does not run on repeat playbook runs:** The **`cicd`** role only calls **`gitlab-ctl reconfigure`** when Ansible **changes** **`gitlab.rb`** (or **`external_url`**). To run it again without editing files, set **`cicd_gitlab_force_reconfigure: true`** in **`group_vars/ci_cd.yml`**, run **`03-ci-cd.yml`**, then set it back to **`false`**.

**`gitlab-ctl reconfigure` failed with `rc: 137`:** Exit **137** = **128 + 9** → process received **SIGKILL** (often **Linux OOM killer** on the **ci-cd** host or container memory limit). Increase **RAM** / **swap** on the VM or LXC, or raise the CT memory; then run **`docker exec -it gitlab gitlab-ctl reconfigure`** again. If logs show **“Cinc Client … is running”**, a second reconfigure overlapped the first — wait for it to finish or **`docker restart gitlab`**, then re-run the playbook (the **`cicd`** role waits until **cinc-client** exits before reconfigure).

**GitLab `db:schema:load` / “server closed the connection unexpectedly”:** The first **`gitlab-ctl reconfigure`** runs **`structure.sql`** in a **single long transaction** (often **10–20+ minutes**). Patroni’s **inner** HAProxy previously used **`on-marked-down shutdown-sessions`**, which could kill that session when health checks flapped. The **`patroni_ha`** template now matches the outer db-lb (**no** **`shutdown-sessions`**, looser **inter**/**fall**) and sets **`statement_timeout` / `idle_in_transaction_session_timeout`** to **0** in **`patroni.yml`**. Re-run **`05-databases.yml`** on all **`databases`** hosts so HAProxy and Patroni config reload, then **`docker exec -it gitlab gitlab-ctl reconfigure`** (or **`03-ci-cd.yml`**). Check **`journalctl -u haproxy`** / **`journalctl -u patroni`** on the primary if it still drops. As a fallback, set **`gitlab_external_db_use_single_patroni_haproxy: true`** in **`group_vars/ci_cd.yml`** and re-run **`03-ci-cd.yml`** so GitLab talks to **one** node **:5000** until the DB is initialized.

### Redeploy GitLab and SonarQube (fresh databases)

Use this when you are **discarding** existing GitLab/Sonar data and want **empty** **`gitlabhq_production`** and **`sonar`** databases on Patroni (**db1–db3** via **`lb_ip:5000`**). Adjust paths if you overrode **`gitlab_data_dir`** / **`sonarqube_data_dir`** in **`group_vars/ci_cd.yml`**.

**0. Prerequisites**

- **`group_vars/all.yml`:** **`apps_postgres_via_lb: true`**, **`postgres_apps_lb_port: 5000`** (or your port), **`gitlab_postgres_password`** / **`sonarqube_postgres_password`** set (Ansible uses the same values for bootstrap **and** container config).
- Inventory includes **`lb_ip`** (Terraform output or **`group_vars`**) and hosts **`ci_cd`**, **`databases`**, **`loadbalancer`** (or whatever **`18-loadbalancer.yml`** targets).
- From the **`ansible/`** directory, use **`ANSIBLE_ROLES_PATH=./roles`** (see **Usage** below) and your usual **`-i`** (e.g. **`inventory/terraform_inventory.py`**).

**1. Stop and remove the containers on the CI/CD host** (SSH to **`ci-cd`**, or use Ansible **`command`** with **`delegate_to`**)

```bash
sudo docker rm -f gitlab sonarqube
```

**2. Wipe host bind-mount data** (Omnibus config, GitLab data/logs, Sonar data — **irreversible**)

```bash
sudo rm -rf /srv/gitlab/* /srv/sonarqube/*
```

(Optional) Recreate empty dirs if needed: **`sudo mkdir -p /srv/gitlab/config /srv/gitlab/logs /srv/gitlab/data /srv/sonarqube/data /srv/sonarqube/logs /srv/sonarqube/extensions`** and fix ownership only if your playbooks expect it — **`03-ci-cd.yml`** will recreate/set what the roles need.

**3. Drop the old PostgreSQL databases** (skip on a **brand-new** cluster where these DBs do not exist yet). Connect as the Patroni superuser (**`postgres`**) to **`lb_ip`** on **`postgres_apps_lb_port`**, e.g.:

```bash
export PGHOST=<lb_ip>
export PGPORT=5000
export PGUSER=postgres
export PGPASSWORD='<patroni_postgres_superuser_password>'
psql -d postgres -v ON_ERROR_STOP=1 <<'SQL'
SELECT pg_terminate_backend(pid)
FROM pg_stat_activity
WHERE datname IN ('gitlabhq_production', 'sonar') AND pid <> pg_backend_pid();
DROP DATABASE IF EXISTS gitlabhq_production;
DROP DATABASE IF EXISTS sonar;
SQL
```

Password is from your **`group_vars/databases.yml`** (or Vault) **`patroni_postgres_superuser_password`**. This **does not** drop **Keycloak**/**Grafana** DBs; only **`gitlabhq_production`** and **`sonar`**.

**4. Ensure the DB stack and VIP are up** (skip if already healthy)

Run from your control machine, in order:

1. **`playbooks/05-databases.yml`** — Patroni / etcd / per-node HAProxy  
2. **`playbooks/18-loadbalancer.yml`** — outer HAProxy on **db-lb** (**VIP** → db1–db3 **:5000**)  
3. **`playbooks/19-app-postgres-bootstrap.yml`** — recreates roles/DBs/extensions (**`gitlabhq_production`**, **`sonar`**, etc.) via **`lb_ip`**

Example:

```bash
cd ansible
export ANSIBLE_ROLES_PATH=./roles
ansible-playbook -i inventory/terraform_inventory.py playbooks/05-databases.yml
ansible-playbook -i inventory/terraform_inventory.py playbooks/18-loadbalancer.yml
ansible-playbook -i inventory/terraform_inventory.py playbooks/19-app-postgres-bootstrap.yml
```

**5. Deploy GitLab and SonarQube**

```bash
ansible-playbook -i inventory/terraform_inventory.py playbooks/03-ci-cd.yml
```

The **`cicd`** role recreates containers, writes **`gitlab.rb`** / **`GITLAB_OMNIBUS_CONFIG`**, and can run **`gitlab-rake db:migrate`** on external PostgreSQL (**`InitSchema`** may take **30+ minutes** — let it finish). SonarQube starts against the empty **`sonar`** database.

**6. Verify**

- **`docker ps`** on **`ci-cd`**: **`gitlab`** and **`sonarqube`** running.  
- Browser: **`http://<ci-cd-ip>`** (GitLab), **`http://<ci-cd-ip>:9000`** (SonarQube).  
- If GitLab **`db:migrate`** fails with read-only errors, set **`gitlab_external_db_use_single_patroni_haproxy: true`** in **`group_vars/ci_cd.yml`** and re-run **`03-ci-cd.yml`**.

**SonarQube database:** Set **`sonarqube_use_external_postgresql`** in **`group_vars/ci_cd.yml`**. **`true`** (default follows **`apps_postgres_via_lb`**) sets **`SONAR_JDBC_*`** to **`lb_ip:5000`**. **`false`** uses the **embedded** DB (H2) inside the container; metadata is stored under **`sonarqube_data_dir/data`** on the host (same bind mounts as before). Switching from JDBC to embedded removes and recreates the **`sonarqube`** container so env vars drop; back up or wipe **`sonarqube_data_dir/data`** if you need a clean start. For production SonarQube, **PostgreSQL** is recommended; embedded is acceptable for small labs.

**SonarQube embedded Elasticsearch:** Sonar bundles **Elasticsearch** under **`sonarqube_data_dir/data/es8`** (and sometimes **`es7`**). After enabling **`SONAR_JDBC_*`**, or if **free disk** on that volume is tight (Elasticsearch **disk watermarks**), logs may show cluster **RED**, **`no_shard_available`**, **503** on **`/metadatas`**, and **`Background initialization failed`**. Aim for **several GB free** and **comfortable headroom** on small roots. **One-shot recovery:** set **`cicd_sonar_reset_elasticsearch_data: true`** in **`group_vars/ci_cd.yml`**, re-run **`03-ci-cd.yml`** (stops **`sonarqube`**, deletes **`es7`/`es8`** on the host), then set it back to **`false`**. **Manual equivalent:** **`docker stop sonarqube`**, **`rm -rf /srv/sonarqube/data/es8 /srv/sonarqube/data/es7`**, **`docker start sonarqube`**.

### Keycloak (`17-keycloak.yml`)

- Run **`08-storage.yml`** first so the cluster has a **default StorageClass**; the Bitnami chart provisions **PostgreSQL** with PVCs that need storage.
- Set **`keycloak_admin_password`**, **`keycloak_postgres_admin_password`**, and **`keycloak_postgres_password`** via **Ansible Vault** or encrypted vars — not committed plaintext in **`group_vars`** (use **`ANSIBLE_VAULT_PASSWORD_FILE`** or **`--ask-vault-pass`** when encrypting).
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

**Do not** run all playbooks with **`ls playbooks/*.yml | sort -V`** for a full lab: that order runs **`03`–`06` before `05`**, so GitLab/Sonar/Grafana can start **without** app databases when **`apps_postgres_via_lb`** is **true**. Use **[Safest run order](#safest-run-order)** instead.

Syntax-check all playbooks (order does not matter):

```bash
ANSIBLE_ROLES_PATH=./roles bash -lc 'for p in playbooks/*.yml; do ansible-playbook -i inventory/terraform_inventory.py "$p" --syntax-check || exit 1; done'
```

## Important Variables To Review Before First Run

- `group_vars/storage.yml`
  - `storage_nfs_server`
  - `storage_nfs_path`
- `group_vars/openstack_integration.yml`
  - OpenStack endpoint/region (currently `https://192.168.1.181/v3`)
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

## Safest run order

Use this for a **fresh lab** when **`apps_postgres_via_lb: true`** (default pattern in **`group_vars/all.yml`**). **Prerequisite:** **`terraform apply`** so VMs exist and dynamic inventory exposes **`lb_ip`** (and the **db-lb** LXC exists before **`18-loadbalancer.yml`**).

| Phase | Playbooks (in order) | Why |
|-------|----------------------|-----|
| **Base** | **`01-setup.yml`** → **`02-k8s.yml`** | Docker/base OS; Kubernetes cluster. |
| **Database tier** | **`05-databases.yml`** → **`18-loadbalancer.yml`** → **`19-app-postgres-bootstrap.yml`** | Patroni on db1–db3; HAProxy on **db-lb**; create app DBs/users **before** GitLab/Sonar/Grafana/Keycloak JDBC. **`18`** requires Terraform **`module.lb`**. |
| **Docker apps** | **`03-ci-cd.yml`** → **`04-observability.yml`** | GitLab on CI-CD; observability VM stack + in-cluster Alloy (needs **`02`**). LocalStack (**`06`**) only if `create_localstack_vm`. |
| **Kubernetes add-ons** | **`23-nfs-server.yml`** → **`07-ingress.yml`** → **`08-storage.yml`** | Ingress controller; **StorageClass** (set **`group_vars/storage.yml`** first). |
| **Registry & identity** | **`16-registry-config.yml`** → **`17-keycloak.yml`** | Registry needs GitLab from **`03`**; Keycloak needs **ingress + storage** if you use Ingress/PVCs. |
| **Platform** | **`09-vault-k8s.yml`** → **`14-dns.yml`** → **`15-logging.yml`** | Vault ↔ K8s; DNS; Loki/Promtail. |
| **Ops** | **`10-backups.yml`** → **`11-security-hardening.yml`** | Backups; **harden last** after SSH access is verified. |
| **Apps & optional** | **`13-app-deployments.yml`** → **`12-openstack-integration.yml`** | Argo CD (needs **`07-ingress.yml`** first for Ingress UI); OpenStack CLI (optional). |

**If `apps_postgres_via_lb` is false:** bundled DBs / embedded Sonar apply; you can run **`03`–`06`** earlier, but **`11`** still after **`05`** if you want Patroni UFW rules applied before hardening narrows the firewall (see Patroni notes above).

**Explicit loop (safe order)** — adjust **`-i`** as you use static or Terraform inventory:

```bash
cd ansible
INV="-i inventory/terraform_inventory.py"
for p in \
  playbooks/01-setup.yml \
  playbooks/02-k8s.yml \
  playbooks/05-databases.yml \
  playbooks/18-loadbalancer.yml \
  playbooks/19-app-postgres-bootstrap.yml \
  playbooks/03-ci-cd.yml \
  playbooks/04-observability.yml \
  playbooks/23-nfs-server.yml \
  playbooks/07-ingress.yml \
  playbooks/08-storage.yml \
  playbooks/16-registry-config.yml \
  playbooks/17-keycloak.yml \
  playbooks/09-vault-k8s.yml \
  playbooks/14-dns.yml \
  playbooks/15-logging.yml \
  playbooks/10-backups.yml \
  playbooks/11-security-hardening.yml \
  playbooks/13-app-deployments.yml \
  playbooks/12-openstack-integration.yml \
  playbooks/20-cloudflared.yml
do
  ansible-playbook $INV "$p" || exit 1
done
```

**Version-sort only for subsets:** `LC_ALL=C sort -V` is fine for **`07`–`15`** alone (keeps **`09` before `10`**) or syntax-checks — **not** for **`01`–`19`** end-to-end when external app PostgreSQL is enabled.

More context: [../INSTALLATION_AND_CONFIGURATION_GUIDE.md §7](../INSTALLATION_AND_CONFIGURATION_GUIDE.md).

