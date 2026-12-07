# Proxmox Private Cloud Lab

Multi-language home lab on **Proxmox**: Terraform provisions VMs/LXCs, Ansible configures the stack, **GitOps** (`gitops/`) targets **Argo CD** on Kubernetes.

## High-level architecture

```mermaid
flowchart TB
  subgraph ws["Workstation"]
    TF["Terraform"]
    ANS["Ansible"]
    PY["Python inventory / scripts"]
  end

  subgraph proxmox["Proxmox host (server)"]
    subgraph vm["QEMU VMs"]
      K8S["k8s-master + k8s-worker1/2"]
      CICD["ci-cd — GitLab, runner, Docker"]
      OBS["observability — Grafana, Prometheus, Loki, Tempo"]
      DHIS["dhis2"]
    end
    subgraph lxc["LXC containers"]
      DB["db1–db3 — Patroni + PostgreSQL"]
      LB["db-lb — HAProxy VIP lb_ip"]
      CIDB["ci-db — CI Postgres"]
    end
    subgraph host["Host services"]
      CF["cloudflared tunnel"]
      NFS["NFS /srv/nfs/k8s"]
      PBS["Proxmox Backup Server → USB datastore"]
    end
  end

  subgraph cluster["Kubernetes cluster"]
    ING["ingress-nginx"]
    ARGO["Argo CD"]
    PLAT["Vault, Keycloak, MinIO, …"]
    ALLOY["Alloy collectors (monitoring)"]
  end

  subgraph git["Git repo"]
    GITOPS["gitops/ cluster + apps"]
  end

  TF --> proxmox
  ANS --> vm
  ANS --> lxc
  ANS --> cluster
  LB --> DB
  CICD -.->|"optional JDBC"| LB
  GITOPS --> ARGO
  ARGO --> PLAT
  ING --> ARGO
  ALLOY -- "logs / metrics / traces" --> OBS
  CF --> OBS
  CF --> ING
  PBS -. "nightly backups" .-> vm
  PBS -. "nightly backups" .-> lxc
```

**Data flow (typical):**

1. **Terraform** (run on the Proxmox host, see [terraform/README.md](terraform/README.md)) → VMs (K8s, CI/CD, observability, dhis2) + LXCs (Patroni nodes, **db-lb**, **ci-db**).
2. **Ansible** → OS, Kubernetes, Patroni HA, load balancer, GitLab/Sonar, ingress, Argo CD.
3. **GitLab CI** (on `ci-cd`) → build/test; image tags updated in Git.
4. **Argo CD** (in cluster) → syncs application charts (UHP repo) and **`gitops/`**.
5. **Alloy** (in cluster) → ships logs, metrics and traces to the **observability VM**; Grafana at **`grafana.alienworkspace.dev`**.
6. **PBS** on the Proxmox host → nightly backups of every guest and the host's own data to a USB drive.

## Documentation map

| Document | Use when |
|----------|----------|
| **[DEPLOYMENT_CHECKLIST.md](DEPLOYMENT_CHECKLIST.md)** | Pre-flight checks, step-by-step deploy, troubleshooting. |
| **[ansible/README.md](ansible/README.md)** | **Playbook order**, group vars, Patroni/GitLab/Argo CD notes. |
| **[INSTALLATION_AND_CONFIGURATION_GUIDE.md](INSTALLATION_AND_CONFIGURATION_GUIDE.md)** | Deep reference: every playbook and role. |
| **[ARCHITECTURE.md](ARCHITECTURE.md)** | Multi-AZ design, technology map, GitOps layout. |
| **[terraform/README.md](terraform/README.md)** | Module layout, outputs, Ansible integration. |
| **[terraform/RUN_ON_PROXMOX_HOST.md](terraform/RUN_ON_PROXMOX_HOST.md)** | Run Terraform on the Proxmox host if the API is unreachable from your Mac. |
| **[gitops/README.md](gitops/README.md)** | Argo CD source tree after **`13-app-deployments.yml`**. |
| **[OBSERVABILITY.md](OBSERVABILITY.md)** | Grafana / Prometheus / Loki / Tempo: log in, query, instrument a service, operate the stack. |
| **[BACKUP_AND_RESTORE.md](BACKUP_AND_RESTORE.md)** | Proxmox Backup Server: what is backed up, restoring guests and host files, rebuilding the setup. |

## Project layout

```text
proxmox-private-cloud/
├── terraform/              # Proxmox VMs/LXCs (modules: vpc, subnet, database, lb, ci_db, instance)
├── ansible/                # Playbooks 01–23, roles, group_vars, inventory
├── gitops/                 # Argo CD: cluster/ (platform) + apps/
├── python/                 # dynamic_inventry.py, check_db_replication.py, …
├── go/cmd/                 # Optional lab CLI (LXC / DB helpers)
└── typescript/             # Optional Pulumi, CDK8s, React dashboard scaffold
```

## Quick start (summary)

Full walkthrough: **[DEPLOYMENT_CHECKLIST.md](DEPLOYMENT_CHECKLIST.md)**.

1. Terraform **on the Proxmox host** (`/root/terraform`, holds the state): sync code, `terraform plan`, then apply — [terraform/RUN_ON_PROXMOX_HOST.md](terraform/RUN_ON_PROXMOX_HOST.md)
2. Align inventory: `ansible/inventory.ini` or `ansible/inventory/terraform_inventory.py`
3. Run Ansible in **[safe order](ansible/README.md#safest-run-order)** (not numeric sort of all playbooks).

**Argo CD UI (after `07-ingress.yml` + `13-app-deployments.yml`):**  
`https://argocd.alienworkspace.dev` — Cloudflare Tunnel (`group_vars/app_deployments.yml`, `playbooks/20-cloudflared.yml`).

**Grafana (after `04-observability.yml`):** `https://grafana.alienworkspace.dev` — see **[OBSERVABILITY.md](OBSERVABILITY.md)**.

**CI/CD defaults:** GitLab with bundled PostgreSQL on the `ci-cd` VM (`group_vars/ci_cd.yml`); **SonarQube runs on its own host (192.168.1.64)** and is no longer deployed on `ci-cd` (`run_sonarqube: false`). Patroni via **`lb_ip`** remains available when **`apps_postgres_via_lb: true`**.

## Languages & tools

| Layer | Tech |
|-------|------|
| Infrastructure | Terraform (HCL), Proxmox provider |
| Configuration | Ansible, Python (inventory/scripts) |
| CI / quality | GitLab CE (Docker on `ci-cd`), SonarQube (separate host 192.168.1.64) |
| Orchestration | Kubernetes (kubeadm), Helm |
| Observability | Grafana, Prometheus, Loki, Tempo (observability VM) + Grafana Alloy (`k8s-monitoring` chart) |
| Backup | Proxmox Backup Server (USB datastore), pgBackRest (PostgreSQL) |
| GitOps | Argo CD, `gitops/` manifests |
| Optional | Go CLI, TypeScript (Pulumi/CDK8s/dashboard) |
