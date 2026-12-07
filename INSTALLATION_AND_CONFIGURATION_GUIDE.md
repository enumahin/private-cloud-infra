# Installation & configuration guide (team reference)

This document explains **what** gets installed and **how** it is configured across **Terraform** (infrastructure) and **Ansible** (OS and services). Read it top-to-bottom once, then use the playbook index as a checklist.

**Related docs**

- [README.md](README.md) — architecture diagram and documentation map.
- [DEPLOYMENT_CHECKLIST.md](DEPLOYMENT_CHECKLIST.md) — pre-flight, step-by-step deploy, troubleshooting.
- [ARCHITECTURE.md](ARCHITECTURE.md) — multi-AZ design and technology map.
- [terraform/README.md](terraform/README.md) — module layout and Terraform contracts.
- [ansible/README.md](ansible/README.md) — playbook order, inventory, commands.
- [gitops/README.md](gitops/README.md) — Argo CD after **`13-app-deployments.yml`**.
- [OBSERVABILITY.md](OBSERVABILITY.md) — Grafana/Prometheus/Loki/Tempo usage, instrumenting services, operating the stack.
- [BACKUP_AND_RESTORE.md](BACKUP_AND_RESTORE.md) — Proxmox Backup Server (set up by hand on the host, not via Ansible).

---

## 1. How the lab is built (two layers)

| Layer | Tool | Responsibility |
|--------|------|----------------|
| **Infrastructure** | **Terraform** (`terraform/`, run **on the Proxmox host** where the state lives) | Creates Proxmox **VMs** (k8s-master/worker1/worker2, ci-cd, observability, dhis2; LocalStack optional) and **LXCs** (PostgreSQL `db1`–`db3`, `db-lb`, `ci-db`), outputs IPs for Ansible. New VMs clone the cloud-init template **`ubuntu-2404-32g`**. |
| **Configuration** | **Ansible** (`ansible/`) | **SSH** into each host as `ansible_user` (default **`devops`**), installs packages, Docker where needed, Kubernetes, databases, monitoring, backups, hardening, etc. |

Nothing in Ansible creates VMs; nothing in Terraform installs `kubeadm` or PostgreSQL replication. **Order:** Terraform apply → Ansible playbooks.

---

## 2. Repository layout (what matters for install/config)

```text
proxmox-private-cloud/
├── terraform/                 # Proxmox VMs/LXCs, variables, outputs
├── ansible/
│   ├── ansible.cfg            # Default inventory path, roles_path, remote_tmp
│   ├── inventory.ini          # Static inventory (optional)
│   ├── inventory/
│   │   ├── terraform_inventory.py   # Dynamic inventory from `terraform output -json`
│   │   └── group_vars → symlink to ../group_vars   # REQUIRED for dynamic inventory + group_vars
│   ├── group_vars/            # Variables per group / global (all.yml, k8s.yml, …)
│   ├── playbooks/             # 01–23 entry points (see §7 for order)
│   └── roles/                 # One role per major concern (see §6)
├── DEPLOYMENT_CHECKLIST.md  # Pre-flight + step-by-step deploy
└── gitops/                    # Argo CD app manifests (after cluster + Argo CD exist)
```

---

## 3. Terraform: what is provisioned

Terraform composes **VPC/subnet** logic, **database LXCs**, and **workload VMs**. Typical outputs consumed by Ansible include:

- `k8s_master_ip`, `k8s_worker_ips`, `ci_cd_ip`, `observability_ip`, `dhis2_ip`, `ci_db_ip`, `localstack_ip` (empty unless `create_localstack_vm`)
- `db_lxc_by_az` / DB hostnames and **`postgres_primary_ip`** (used by PostgreSQL replication vars)

The code **mirrors the live guests** (sizes, per-node disks, serial consoles, hand-added bind mounts ignored); `terraform plan` on the host must show **no changes** for existing guests. Resize running VMs by hand (`qm set` + controlled reboot), then update the variables — the provider reboots VMs itself when it applies RAM/CPU changes. `nexus-server` (CT 109) is deliberately **not** managed (import would replace it).

**You must** run `terraform init` / `apply` (or have state with outputs) before using **`ansible/inventory/terraform_inventory.py`**. If outputs are empty, Ansible sees no hosts.

Details: [terraform/README.md](terraform/README.md).

---

## 4. Ansible: inventory and variables

### 4.1 Static vs dynamic inventory

- **`ansible/inventory.ini`** — You set `ansible_host=…` per VM/LXC. Good for debugging or when Terraform is not on the same machine.
- **`ansible/inventory/terraform_inventory.py`** — Runs `terraform output -json` (from `../terraform` or `TF_DIR`) and builds groups `k8s_master`, `k8s_workers`, `ci_cd`, `observability`, `localstack`, `databases`, plus capability groups (`ingress`, `storage`, …).

**Important:** For dynamic inventory, **`ansible/inventory/group_vars` must symlink to `ansible/group_vars`** so Ansible loads `group_vars/*.yml`. Without it, variables like `gitlab_data_dir` or image names can be undefined. See [ansible/README.md](ansible/README.md).

### 4.2 Global and group variables

| File | Purpose |
|------|---------|
| `ansible/group_vars/all.yml` | `ansible_user`, timezone, default Docker-on, `k8s_region`, supplementary groups for `devops`. |
| `ansible/group_vars/k8s.yml` | **`common_install_docker: false`** on K8s nodes (kubelet uses **containerd**, not Docker). Pod CIDR, kubeadm token TTL, **`k8s_package_version`** (exact kubelet/kubeadm/kubectl, held — must not exceed the API server). |
| `ansible/group_vars/databases.yml` | PostgreSQL version, **primary host/IP**, replication CIDR, `listen_addresses`, UFW for 5432, etc. |
| `ansible/group_vars/ci_cd.yml` | GitLab images, ports (**GitLab SSH host port ≠ 22**, default **2222**), data dir. **`run_sonarqube: false`** (SonarQube moved to 192.168.1.64; data kept in `/srv/sonarqube`). |
| `ansible/group_vars/observability.yml` | Extra LAN scrape jobs (**Patroni** `:8008/metrics`) and the grafana.com dashboards to provision. Images/retention in **`roles/observability/defaults`**. |
| `ansible/group_vars/proxmox.yml` | Cloudflare tunnel on the Proxmox host: **`cloudflared_tunnel_id`**, **`cloudflared_ingress`** (ordered route list mirroring the live config), **`cloudflared_hosts_entries`** (`/etc/hosts` names the routes use). |
| `ansible/group_vars/nfs_server.yml` | NFS export on the Proxmox host (`/srv/nfs/k8s` → `192.168.1.0/24`) for **`08-storage.yml`**. |
| `ansible/group_vars/storage.yml` | **NFS server + path** for the Kubernetes storage class (required before `08-storage.yml`). |
| Others | `dns.yml`, `backups.yml`, `registry_config.yml`, `openstack_integration.yml`, `vault_k8s.yml`, … — review before first run. |

**Secrets:** Prefer **`ansible-vault`** for passwords (OpenStack, DB replication password, GitLab secrets). Do not commit production secrets in plain text.

---

## 5. Playbooks (ordered): hosts, roles, what happens

Below, **“installs”** means package or container images; **“configures”** means files, systemd, Kubernetes API objects, or firewall rules.

### `01-setup.yml` — **hosts: `all`**

| Role | Installs / configures |
|------|------------------------|
| **common** | `apt update`; optional `dpkg --configure -a` / `apt-get -f install`; optional dist-upgrade (off by default); **essential packages** (curl, git, vim, ca-certificates, …); on most groups **`docker.io`** (unless `common_install_docker: false` or **docker-ce** fully installed); waits for **Docker socket**, optional repair; **`python3-docker`** for Ansible `docker_container`; adds **`ansible_user`** to `docker`, `sudo`, `adm`, `systemd-journal` where those groups exist; timezone (`UTC` from vars). |

**Override:** `k8s` and `databases` groups turn off Docker via `group_vars` where appropriate.

---

### `02-k8s.yml` — **hosts: `k8s_master`, `k8s_workers`**

| Role | Installs / configures |
|------|------------------------|
| **common** | Same as 01 (on workers/master: no Docker). |
| **k8s** | Prereqs (`apt-transport-https`, `curl`, `gnupg`, …); **`/etc/apt/keyrings`**, Kubernetes **apt repo** (pkgs.k8s.io, version list in role defaults); **`curl`** fetches `Release.key`, **`gpg --batch --no-tty --dearmor`** writes keyring (avoids TTY / Python `get_url` issues); **`kubelet`, `kubeadm`, `kubectl`** — pinned to **`k8s_package_version`** and **`apt-mark hold`** when set; **`k8s_node_extra_packages`** (default **`nfs-common`** for NFS PVs); **containerd** tuned for **systemd cgroup**; **sysctls** for bridge/forwarding; **master:** `kubeadm init` (if no `admin.conf`), publishes a join line for the worker play; **workers:** `kubeadm join` (join line from the master in the same run, else **`k8s_join_token`** / **`k8s_ca_cert_hash`**); **master:** **topology labels** (`topology.kubernetes.io/zone`). |

**You need:** SSH to all nodes. A full run joins workers automatically. To add **one** worker to a live cluster without touching the master (the master play restarts kubelet and re-applies Flannel from `latest`), run with **`--limit <worker>`** and pass a fresh token via `-e k8s_join_token=… k8s_ca_cert_hash=…`, then label its zone by hand ([DEPLOYMENT_CHECKLIST.md](DEPLOYMENT_CHECKLIST.md), Step 4).

---

### `03-ci-cd.yml` — **hosts: `ci_cd`**

| Role | Installs / configures |
|------|------------------------|
| **common** | Docker + user groups (see 01). |
| **cicd** | Directories under **`gitlab_data_dir`**; **`docker_socket_ready`**; **`docker_container`** **GitLab CE** (ports 80/443, **SSH mapped to host `gitlab_ssh_port`**, default **2222** — avoids conflict with host **sshd:22**); **`GITLAB_OMNIBUS_CONFIG`** sets advertised SSH port; **SonarQube** container with bind mounts under **`sonarqube_data_dir`** only when **`run_sonarqube: true`** — currently **false** (SonarQube runs on 192.168.1.64). |

---

### `04-observability.yml` — **hosts: `observability`**

| Role | Installs / configures |
|------|------------------------|
| **common** | Docker (unless overridden). |
| **observability** | **`docker-compose-v2`**; **`/opt/observability`** with a Compose project **`observability`**: **Grafana 13**, **Prometheus 3** (remote-write + OTLP receiver, 15d/12GB), **Loki 3** (TSDB v13, 7d), **Tempo 2.10** (OTLP 4317/4318, metrics-generator → Prometheus, 3d), **node-exporter**; provisioned data sources (Prometheus/Loki/Tempo cross-linked) and grafana.com dashboards; Grafana admin password **generated on the VM** (`/opt/observability/secrets/`); restarts only services whose config changed; waits for all health endpoints. |

**Second play — hosts: `k8s_master`**

| Role | Installs / configures |
|------|------------------------|
| **k8s_monitoring** | Helm: **`prometheus-operator-crds`** (CRDs only) and **`grafana/k8s-monitoring`** (pinned) in namespace **`monitoring`** with values from **`templates/values.yaml.j2`**: Alloy collectors (`alloy-metrics`, `alloy-logs`, `alloy-receiver` OTLP 4317/4318, `alloy-singleton`), kube-state-metrics, node-exporter; destinations = the observability VM (Prometheus remote-write, Loki push, Tempo OTLP gRPC). |

**Requires:** observability VM from Terraform (`create_observability_vm`), host in **`[observability]`**, a working cluster. Public URL via **`20-cloudflared.yml`**. Usage and instrumentation: [OBSERVABILITY.md](OBSERVABILITY.md).

---

### `05-databases.yml` — **hosts: `databases`**

| Role | Installs / configures |
|------|------------------------|
| **patroni_ha** | **etcd** (3-member static cluster, one member per LXC); **Patroni** in a Python venv (`/opt/patroni/venv`) managing **`postgresql-{{ postgres_version }}`** with automatic failover; **HAProxy** on each node: **`postgres_primary`** on port **`patroni_haproxy_write_port`** (default **5000**) routes TCP to the **current** Patroni primary using HTTP health checks against Patroni REST (**`/primary`** on port **8008**); optional **`postgres_replicas`** on **`patroni_haproxy_read_port`** (**5001**). **UFW** allows **`postgres_replication_cidr`** to **2379/2380** (etcd), **8008** (Patroni REST), **5432**, and HAProxy ports. |

**Notes:** Clients that need the writable primary should use **`<any-db-host>:5000`** (or DNS round-robin). The legacy **`postgres_replication`** role (manual `pg_basebackup`) remains in **`roles/postgres_replication/`** for reference only. **Secrets:** set **`patroni_postgres_superuser_password`** and **`postgres_replication_password`** via Vault for production; **`10-backups.yml`** uses **`backup_postgres_via_haproxy`** + **`/root/.pgpass`** on database hosts when enabled in **`group_vars/databases.yml`**. **Destructive etcd/Patroni reset:** set both **`patroni_purge_data`** and **`patroni_purge_data_confirm`** (see **`roles/patroni_ha/defaults`**). **Pre-deploy:** see **ansible/README.md** → **Service notes** → **Patroni** (UFW order, masking check, **`wait_for`** on localhost).

---

### `06-localstack.yml` — **hosts: `localstack`**

| Role | Installs / configures |
|------|------------------------|
| **common** | Docker stack. |
| **localstack** | Data dir; **`docker_socket_ready`**; **Docker CLI**: pull image, **run**/**start** **LocalStack** with **edge port** → container **4566**, `SERVICES`, optional **DEBUG**, volume for data + (optional) docker.sock mount. |

---

### `07-ingress.yml` — **hosts: `k8s_master`**

| Role | Installs / configures |
|------|------------------------|
| **common**, **k8s** | Tags **`always`** so a partial run still bootstraps cluster bits before ingress. |
| **ingress** | **Helm** (curl install script if missing); **ingress-nginx** Helm **upgrade --install** using **`admin.conf`** kubeconfig. |

---

### `08-storage.yml` — **hosts: `k8s_master`**

| Role | Installs / configures |
|------|------------------------|
| **common**, **k8s** | Same `always` pattern. |
| **storage** | Asserts **`storage_nfs_server`** / **`storage_nfs_path`**; **NFS subdir external provisioner** Helm chart; default **StorageClass**. |

---

### `09-vault-k8s.yml` — **hosts: `k8s_master`**

| Role | Installs / configures |
|------|------------------------|
| **common**, **k8s** | `always`. |
| **vault_k8s** | HashiCorp **apt** repo; **`vault`** CLI package; configures **Kubernetes auth** in Vault at **`vault_address`** using **`vault_kubeconfig`** and a **service account token** (see role for exact `vault write` paths). |

**Note:** Points at a **Vault** endpoint (e.g. observability VM); ensure that Vault is up and reachable.

---

### `10-backups.yml` — **hosts: `databases`, `ci_cd`, `observability`**

| Role | Installs / configures |
|------|------------------------|
| **backups** | Optional apt/Python repair; **restic**, **`postgresql-client`**, **tar**; **`backup_root_dir`**; scripts: **`backup-postgres.sh`** (`pg_dumpall`), **`backup-gitlab.sh`** (docker exec + tar `/srv/gitlab`), **`backup-vault.sh`** (tar `/var/lib/vault`); **cron** schedules; **retention** `find … -mtime`. |

Toggle pieces with **`backup_*_enabled`** in `group_vars/backups.yml`.

---

### `11-security-hardening.yml` — **hosts: `all`**

| Role | Installs / configures |
|------|------------------------|
| **security_hardening** | Apt repair options; optional **Python 3.10** alignment on Ubuntu 22.04; **ufw**, **fail2ban**, **auditd**; **SSH** (`PermitRootLogin`, `PasswordAuthentication`); **UFW** allow OpenSSH, **default deny** incoming; **fail2ban** sshd jail (Debian journal backend where needed); other hardening tasks in role. |

**Warning:** Lock yourself out if SSH keys are wrong — test on one host first. **`05-databases.yml`** opens **etcd**, **Patroni**, **Postgres**, and **HAProxy** ports for **`postgres_replication_cidr`** via **`patroni_ha`**; if you run **11** before **05**, run **05** again or ensure UFW rules exist.

---

### `12-openstack-integration.yml` — **hosts: `ci_cd`**

| Role | Installs / configures |
|------|------------------------|
| **openstack_integration** | **python3-pip** toolchain; **`python-openstackclient`** via pip (PEP 668 env var where needed); **`/root/.config/openstack/clouds.yaml`** from template (edit **`openstack_*`** vars / vault). |

---

### `13-app-deployments.yml` — **hosts: `k8s_master`**

| Role | Installs / configures |
|------|------------------------|
| **common**, **k8s** | `always`. |
| **app_deployments** | **kubectl** path discovery; **Helm**; optional **Argo CD** (`deploy_argocd`) via **argo** Helm repo with **Ingress** (`argocd_ingress_*`, default **`argocd.lab.local`** — requires **`07-ingress.yml`** first); optional **demo** nginx app. |

---

### `14-dns.yml` — **hosts: `observability`**

| Role | Installs / configures |
|------|------------------------|
| **common** | Base packages/Docker per group vars. |
| **dns** | **`dnsmasq`**; **upstream resolvers**; **static host records** from **`dns_hosts`** / **`dns_domain`**; enable **dnsmasq** service. |

---

### `15-logging.yml` — **hosts: `k8s_master`**

| Role | Installs / configures |
|------|------------------------|
| **common**, **k8s** | `always`. |
| **logging** | **Helm**; **Grafana** repo; **Loki** chart with **Promtail** enabled (Grafana chart dependency disabled in current task set). |

---

### `16-registry-config.yml` — **hosts: `ci_cd`**

| Role | Installs / configures |
|------|------------------------|
| **common** | Base + Docker. |
| **registry_config** | **`docker_socket_ready`**; **`gitlab.rb`** under **`gitlab_config_path`**: **registry_external_url**, **registry_nginx** listen port, enable registry; **`docker start gitlab`** if container exists but stopped; **wait** for `docker exec`; **`gitlab-ctl reconfigure`** inside container (**async/poll** for long Omnibus/Cinc runs). |

**Requires** the **`gitlab`** container from **`03-ci-cd.yml`** at least once.

---

### `17-keycloak.yml` — **hosts: `k8s_master`**

| Role | Installs / configures |
|------|------------------------|
| **common**, **k8s** | `always`. |
| **keycloak** | **Helm** (**Bitnami** `keycloak` chart); **values** from **`roles/keycloak/templates/keycloak-values.yaml.j2`**. When **`apps_postgres_via_lb`** ( **`group_vars/all.yml`** ), **`postgresql.enabled: false`** and **`externalDatabase`** → **`lb_ip:5000`**. Otherwise bundled PostgreSQL subchart. Optional **Ingress** + **`ingressClassName: nginx`**. |

**Recommended:** run **`07-ingress.yml`** first if **`keycloak_ingress_enabled`**; run **`08-storage.yml`** so the cluster has a **default StorageClass** for PostgreSQL PVCs.

---

### `18-loadbalancer.yml` — **hosts: `loadbalancer`**

| Role | Installs / configures |
|------|------------------------|
| **common** | Base packages (Docker off via **`group_vars/loadbalancer.yml`**). |
| **loadbalancer** | **HAProxy** listens on **`lb_listen_port`** (default **5000**); **`balance roundrobin`** with TCP checks to each **`databases`** host **`ansible_host:lb_backend_port`** (each node’s Patroni HAProxy). **UFW** allows **`lb_listen_port`** from **`lb_ufw_client_cidr`**. |

**Requires:** **`terraform apply`** for **`module.lb`** (LXC **`db-lb`**); **`inventory/terraform_inventory.py`** reads **`lb_ip`**. Run **`05-databases.yml`** first so db1–db3 expose **:5000**. **App JDBC URL:** **`postgresql://user:pass@<lb_ip>:5000/db`** (use Terraform output **`lb_ip`**).

### `19-app-postgres-bootstrap.yml` — **hosts: `databases`**

| Role | Installs / configures |
|------|------------------------|
| **postgres_apps_bootstrap** | Creates **Keycloak** / **GitLab** / **SonarQube** databases and roles on Patroni. **Default:** connect via **`lb_ip:5000`** (outer db-lb). Set **`postgres_apps_bootstrap_use_lb_vip: false`** to use only the first DB node’s **`:5000`**. Requires **`community.postgresql`**. |

**Order:** **`05-databases.yml`** → **`18-loadbalancer.yml`** → **`19-app-postgres-bootstrap.yml`** → **`03-ci-cd.yml`** / **`17-keycloak.yml`**. Set **`apps_postgres_via_lb: false`** in **`group_vars/all.yml`** to keep bundled DBs and embedded Sonar DB.

---

### `20-cloudflared.yml` — **hosts: `ci_cd`, `proxmox`, `k8s_master`**

| Role | Installs / configures |
|------|------------------------|
| **common** | Base packages on the Proxmox host (`hosts: proxmox`). |
| **cloudflared** | Tunnel credentials check (`/root/.cloudflared/<id>.json`; tracked with a **`cloudflared_cred_present`** fact); **`cloudflared`** package; **`/etc/hosts`** lines from **`cloudflared_hosts_entries`**; **`/etc/cloudflared/config.yml`** rendered from the ordered **`cloudflared_ingress`** list (+ `http_status:404` catch-all), validated with `cloudflared tunnel ingress validate`; restart only when the config changes. The `k8s_master` play (in-cluster connector) is skipped while **`cloudflared_argocd_use_k8s_connector: false`**. |

**Add a public hostname:** append `{hostname, service, origin_request}` to **`cloudflared_ingress`**, run `cloudflared tunnel route dns <tunnel-id> <hostname>` once on the host, dry-run **`--check --diff --limit server`** (only your lines should change), then apply. The play also runs **`common`** (apt update) on the host.

---

### `23-nfs-server.yml` — **hosts: `proxmox`**

| Role | Installs / configures |
|------|------------------------|
| **common**, **nfs_server** | **`nfs-kernel-server`**; export **`/srv/nfs/k8s`** to **`192.168.1.0/24`** (`rw,sync,no_subtree_check,no_root_squash`); `exportfs -ra` on change. |

**Then** set **`storage_nfs_server: 192.168.1.108`** (`group_vars/storage.yml`) and run **`08-storage.yml`** (nfs-subdir provisioner → StorageClass **`nfs-client`**).

---

## 6. Roles (quick index)

| Role | Typical concern |
|------|------------------|
| **common** | Apt hygiene, Docker.io vs docker-ce policy, socket wait, `devops` groups, timezone. |
| **k8s** | Kubernetes apt, packages, containerd, kubeadm init/join, sysctl, optional labels. |
| **cicd** | GitLab CE (+ SonarQube when `run_sonarqube`). |
| **observability** | Grafana, Prometheus, Loki, Tempo, node-exporter via Docker Compose on the observability VM. |
| **k8s_monitoring** | Alloy collectors (`grafana/k8s-monitoring`) + Prometheus Operator CRDs → observability VM. |
| **cloudflared** | Cloudflare tunnel on the Proxmox host; routes from `cloudflared_ingress`. |
| **nfs_server** | NFS export on the Proxmox host for Kubernetes PVs. |
| **patroni_ha** | etcd + Patroni + HAProxy automatic failover on **`databases`**. Legacy **`postgres_replication`** (manual `pg_basebackup`) kept for reference. |
| **loadbalancer** | Front HAProxy on **`db-lb`** to db1–db3 **:5000** (single stable IP for clients). |
| **localstack** | LocalStack in Docker. |
| **ingress** | ingress-nginx Helm. |
| **storage** | NFS provisioner Helm + default StorageClass. |
| **vault_k8s** | Vault CLI + K8s auth wiring. |
| **backups** | Cron + scripts + restic. |
| **security_hardening** | UFW, fail2ban, auditd, SSH policy. |
| **openstack_integration** | OpenStack client + clouds.yaml. |
| **app_deployments** | Argo CD Helm + demo app. |
| **dns** | dnsmasq lab DNS. |
| **logging** | Loki + Promtail (Helm). |
| **keycloak** | Keycloak (Bitnami Helm); bundled Postgres or external via **`lb_ip`**. |
| **postgres_apps_bootstrap** | App DB/users on Patroni through **`lb_ip`**. |
| **registry_config** | GitLab Container Registry in `gitlab.rb` + reconfigure. |
| **loadbalancer** | HAProxy on **`db-lb`** LXC; TCP balance to **db1–db3:5000** (Patroni front). |

---

## 7. Suggested playbook order (fresh lab)

1. **`01`** — Base OS + Docker on all hosts that need it.  
2. **`02`** — Kubernetes cluster. **`23`** — NFS on the Proxmox host (before **`08`**).  
3. **`03`–`06`** — CI/CD, observability, databases, LocalStack (order can shift slightly; **databases** need etcd/Patroni connectivity between db1–db3).  
4. **`18`** — Load balancer LXC (**after `05`** and **`terraform apply`** creating module **`lb`**).  
5. **`07`**, **`08`** — Ingress, then storage (**set NFS vars first**).  
6. **`16`** — GitLab registry (**after GitLab container exists**).  
7. **`17`** — Keycloak (**after ingress + storage** if using Ingress/PVCs).  
8. **`09`** — Vault ↔ K8s (**Vault must be reachable**).  
9. **`14`** — DNS. **`04`** — observability VM + in-cluster Alloy (needs **`02`**); **`15`** (old loki-stack) is superseded.  
10. **`20`** — Cloudflare tunnel routes (Grafana, Argo CD, apps).  
11. **`10`** — Backups.  
12. **`11`** — Hardening (**after** you are sure SSH access is safe).  
13. **`13`** — Argo CD / sample apps.  
14. **`12`** — OpenStack CLI (optional).

You can run the full loop (use **version sort** so `09` runs before `10`; plain glob order is not guaranteed):

```bash
cd ansible
while IFS= read -r p; do
  ansible-playbook -i inventory/terraform_inventory.py "$p"
done < <(ls playbooks/*.yml | LC_ALL=C sort -V)
```

For a subset, follow the numbered intent in §7 above.

---

## 8. Troubleshooting pointers (symptom → where to look)

| Symptom | Check |
|---------|--------|
| Ansible: undefined `gitlab_*` / `prometheus_*` | **`inventory/group_vars` → `../group_vars`** symlink; role **defaults**. |
| `get_url` / `cert_file` / HTTPS errors on controller | **k8s role** uses **`curl`** for Kubernetes apt key — update repo; controller Python/Ansible mismatch. |
| `gpg` / `/dev/tty` | **File-based dearmor** in **k8s** role; no pipe to gpg. |
| `set -o pipefail` under `/bin/sh` | Shell tasks use **`executable: /bin/bash`** where `pipefail` is used. |
| GitLab **port 22** in use | **`gitlab_ssh_port: 2222`** + **`gitlab_shell_ssh_port`** in Omnibus env (**cicd** role). |
| **`docker exec gitlab` — not running** | **`16-registry-config`**: **`docker start`**, wait, reconfigure; free disk on host. |
| **`gitlab-ctl reconfigure` — Cinc already running** | Normal **queue**; wait; Ansible uses **async/poll** for long runs. |
| Proxmox host `apt update` → **401** from `enterprise.proxmox.com` | Rename **`pbs-enterprise.sources`** / **`pve-enterprise.sources`** in `/etc/apt/sources.list.d/` to `*.disabled` (no subscription). |
| `cloudflared` play: **`object of type 'dict' has no attribute 'stat'`** | Fixed: credentials presence is tracked in **`cloudflared_cred_present`**; update the role. |
| New worker **kubelet newer than API server** | Set **`k8s_package_version`** to the control-plane version before joining. |
| No logs/metrics/traces in Grafana | [OBSERVABILITY.md §6](OBSERVABILITY.md#6-troubleshooting). |
| PostgreSQL **Patroni / etcd** issues | **UFW** for **2379/2380/8008/5432/5000** from **`postgres_replication_cidr`**; **`journalctl -u patroni`**, **`journalctl -u etcd`**; **`patronictl -c /etc/patroni/patroni.yml list`**. |
| **`lineinfile` `mode: preserve`** error | Older Ansible: **omit `mode`** on `lineinfile` (fixed in **security_hardening** and legacy **postgres_replication**). |

---

## 9. GitOps (after Kubernetes + Argo CD)

The **`gitops/`** tree holds cluster-wide and app manifests for **Argo CD**. Run **`07-ingress.yml`** then **`13-app-deployments.yml`** (Ingress UI default: **`http://argocd.lab.local`**). Set **`spec.source.repoURL`** in **`gitops/cluster/argocd/application-root.yaml`**. See [gitops/README.md](gitops/README.md).

---

## 10. Ownership & changes

When you add a playbook or role:

1. Document it here (§5 table + §6 index).  
2. Add **`group_vars`** defaults and comments for required secrets.  
3. Update [ansible/README.md](ansible/README.md) playbook list if numbering changes.

---

*Last updated to match the `proxmox-private-cloud` Ansible/Terraform layout; adjust names if your fork renames hosts or playbooks.*
