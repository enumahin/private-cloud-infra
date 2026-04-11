# Installation & configuration guide (team reference)

This document explains **what** gets installed and **how** it is configured across **Terraform** (infrastructure) and **Ansible** (OS and services). Read it top-to-bottom once, then use the playbook index as a checklist.

**Related docs**

- [GETTING_STARTED.md](GETTING_STARTED.md) — first-time execution from your laptop (Terraform apply, inventory, SSH).
- [terraform/README.md](terraform/README.md) — module layout and Terraform contracts.
- [ansible/README.md](ansible/README.md) — Ansible directory layout, inventory groups, commands.

---

## 1. How the lab is built (two layers)

| Layer | Tool | Responsibility |
|--------|------|----------------|
| **Infrastructure** | **Terraform** (`terraform/`) | Creates Proxmox **VMs** (Kubernetes, CI/CD, observability, LocalStack) and **LXCs** (PostgreSQL nodes `db1`–`db3`), networking inputs, outputs IPs for Ansible. |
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
│   ├── playbooks/             # 01–16 ordered entry points
│   └── roles/                 # One role per major concern (see §6)
├── GETTING_STARTED.md         # Step-by-step from workstation
└── gitops/                    # Argo CD app manifests (after cluster + Argo CD exist)
```

---

## 3. Terraform: what is provisioned

Terraform composes **VPC/subnet** logic, **database LXCs**, and **workload VMs**. Typical outputs consumed by Ansible include:

- `k8s_master_ip`, `k8s_worker_ips`, `ci_cd_ip`, `observability_ip`, `localstack_ip`
- `db_lxc_by_az` / DB hostnames and **`postgres_primary_ip`** (used by PostgreSQL replication vars)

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
| `ansible/group_vars/k8s.yml` | **`common_install_docker: false`** on K8s nodes (kubelet uses **containerd**, not Docker). Pod CIDR, kubeadm token TTL. |
| `ansible/group_vars/databases.yml` | PostgreSQL version, **primary host/IP**, replication CIDR, `listen_addresses`, UFW for 5432, etc. |
| `ansible/group_vars/ci_cd.yml` | GitLab/SonarQube images, ports (**GitLab SSH host port ≠ 22**, default **2222**), data dir. |
| `ansible/group_vars/observability.yml` | Prometheus/Grafana/**Vault** image (`hashicorp/vault`), ports. |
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
| **k8s** | Prereqs (`apt-transport-https`, `curl`, `gnupg`, …); **`/etc/apt/keyrings`**, Kubernetes **apt repo** (pkgs.k8s.io, version list in role defaults); **`curl`** fetches `Release.key`, **`gpg --batch --no-tty --dearmor`** writes keyring (avoids TTY / Python `get_url` issues); **`kubelet`, `kubeadm`, `kubectl`**; **containerd** tuned for **systemd cgroup**; **sysctls** for bridge/forwarding; **master:** `kubeadm init` (if no `admin.conf`); **workers:** `kubeadm join` (needs token/hash vars from your process); **master:** optional **topology labels** (`topology.kubernetes.io/zone`). |

**You need:** SSH to all nodes; workers need valid **`k8s_join_token`** and **`k8s_ca_cert_hash`** (often from a prior master run or manual `kubeadm token`).

---

### `03-ci-cd.yml` — **hosts: `ci_cd`**

| Role | Installs / configures |
|------|------------------------|
| **common** | Docker + user groups (see 01). |
| **cicd** | Directories under **`gitlab_data_dir`**; **`docker_socket_ready`**; **`docker_container`** **GitLab CE** (ports 80/443, **SSH mapped to host `gitlab_ssh_port`**, default **2222** — avoids conflict with host **sshd:22**); **`GITLAB_OMNIBUS_CONFIG`** sets advertised SSH port; **SonarQube** container with bind mounts under **`sonarqube_data_dir`** (default **`/srv/sonarqube`**: data, logs, extensions). |

---

### `04-observability.yml` — **hosts: `observability`**

| Role | Installs / configures |
|------|------------------------|
| **common** | Docker (unless overridden). |
| **observability** | **`docker_socket_ready`**; containers: **Prometheus**, **Grafana**, **`hashicorp/vault`** (not `library/vault`); **Trivy** install script. |

---

### `05-databases.yml` — **hosts: `databases`**

| Role | Installs / configures |
|------|------------------------|
| **postgres_replication** | **`postgresql-{{ version }}`**; **primary (`postgres_primary_host`):** replication role + password, **`pg_hba.conf`** replication line, **`postgresql.conf` `listen_addresses`** (default `*`), **UFW allow 5432** from **`postgres_replication_cidr`**, restart/reload as needed; **replicas:** stop cluster, wipe data dir, **`pg_basebackup`** from **`postgres_primary_ip`** ( **`become_user: postgres`** + `PGPASSWORD` — no `sudo -E` home issue), **`standby.signal` / primary_conninfo** via `-R`, start PostgreSQL. |

**Order:** Primary tasks must run before replicas can clone; play serial/fork behavior means keep **`db1`** reachable first. Align **`postgres_primary_ip`** with Terraform/inventory.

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

**Warning:** Lock yourself out if SSH keys are wrong — test on one host first. **PostgreSQL primary** playbook opens **5432** for replication CIDR in **`postgres_replication`**; if you run **11** before **05**, run **05** again or ensure UFW rule exists.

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
| **app_deployments** | **kubectl** path discovery; **Helm**; **namespace**; optional **Argo CD** (`deploy_argocd`) via **argo** Helm repo; optional **demo** nginx **Deployment**/**Service** YAML applied with kubectl. |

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
| **keycloak** | **Helm** (**Bitnami** `keycloak` chart); bundled **PostgreSQL** subchart; **values** from **`roles/keycloak/templates/keycloak-values.yaml.j2`** (admin + DB passwords, optional **Ingress** + **`ingressClassName: nginx`**). |

**Recommended:** run **`07-ingress.yml`** first if **`keycloak_ingress_enabled`**; run **`08-storage.yml`** so the cluster has a **default StorageClass** for PostgreSQL PVCs.

---

## 6. Roles (quick index)

| Role | Typical concern |
|------|------------------|
| **common** | Apt hygiene, Docker.io vs docker-ce policy, socket wait, `devops` groups, timezone. |
| **k8s** | Kubernetes apt, packages, containerd, kubeadm init/join, sysctl, optional labels. |
| **cicd** | GitLab CE + SonarQube Docker. |
| **observability** | Prometheus, Grafana, Vault container, Trivy. |
| **postgres_replication** | PostgreSQL HA-style replica setup via `pg_basebackup`. |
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
| **keycloak** | Keycloak + PostgreSQL (Bitnami Helm). |
| **registry_config** | GitLab Container Registry in `gitlab.rb` + reconfigure. |

---

## 7. Suggested playbook order (fresh lab)

1. **`01`** — Base OS + Docker on all hosts that need it.  
2. **`02`** — Kubernetes cluster.  
3. **`03`–`06`** — CI/CD, observability, databases, LocalStack (order can shift slightly; **databases** need network to primary).  
4. **`07`**, **`08`** — Ingress, then storage (**set NFS vars first**).  
5. **`16`** — GitLab registry (**after GitLab container exists**).  
6. **`17`** — Keycloak (**after ingress + storage** if using Ingress/PVCs).  
7. **`09`** — Vault ↔ K8s (**Vault must be reachable**).  
8. **`14`**, **`15`** — DNS, logging.  
9. **`10`** — Backups.  
10. **`11`** — Hardening (**after** you are sure SSH access is safe).  
11. **`13`** — Argo CD / sample apps.  
12. **`12`** — OpenStack CLI (optional).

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
| PostgreSQL **replication timeout** | **`listen_addresses`**, **UFW 5432** from replication CIDR, **`postgres_primary_ip`**, network between AZs. |
| **`lineinfile` `mode: preserve`** error | Older Ansible: **omit `mode`** on `lineinfile` (fixed in **postgres_replication** / **security_hardening**). |

---

## 9. GitOps (after Kubernetes + Argo CD)

The **`gitops/`** tree holds cluster-wide and app manifests for **Argo CD**. Deploy **Argo CD** first (**`13-app-deployments.yml`**), then point Argo at this repo/path. See [gitops/README.md](gitops/README.md).

---

## 10. Ownership & changes

When you add a playbook or role:

1. Document it here (§5 table + §6 index).  
2. Add **`group_vars`** defaults and comments for required secrets.  
3. Update [ansible/README.md](ansible/README.md) playbook list if numbering changes.

---

*Last updated to match the `proxmox-private-cloud` Ansible/Terraform layout; adjust names if your fork renames hosts or playbooks.*
