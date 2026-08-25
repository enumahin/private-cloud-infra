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
      K8S["k8s-master + workers"]
      CICD["ci-cd — GitLab, SonarQube, Docker"]
      OBS["observability VM"]
    end
    subgraph lxc["LXC containers"]
      DB["db1–db3 — Patroni + PostgreSQL"]
      LB["db-lb — HAProxy VIP lb_ip"]
    end
  end

  subgraph cluster["Kubernetes cluster"]
    ING["ingress-nginx"]
    ARGO["Argo CD"]
    PLAT["Vault, Loki, Keycloak, …"]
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
```

**Data flow (typical):**

1. **Terraform** → VMs (K8s, CI/CD, observability) + LXCs (Patroni nodes, **db-lb**).
2. **Ansible** → OS, Kubernetes, Patroni HA, load balancer, GitLab/Sonar, ingress, Argo CD.
3. **GitLab CI** (on `ci-cd`) → build/test; image tags updated in Git.
4. **Argo CD** (in cluster) → syncs **`gitops/`** (Istio, observability, demo apps).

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

## Project layout

```text
proxmox-private-cloud/
├── terraform/              # Proxmox VMs/LXCs (modules: vpc, database, lb, instance)
├── ansible/                # Playbooks 01–19, roles, group_vars, inventory
├── gitops/                 # Argo CD: cluster/ (platform) + apps/
├── python/                 # dynamic_inventry.py, check_db_replication.py, …
├── go/cmd/                 # Optional lab CLI (LXC / DB helpers)
└── typescript/             # Optional Pulumi, CDK8s, React dashboard scaffold
```

## Quick start (summary)

Full walkthrough: **[DEPLOYMENT_CHECKLIST.md](DEPLOYMENT_CHECKLIST.md)**.

1. `cd terraform && terraform init && terraform apply`
2. Align inventory: `ansible/inventory.ini` or `ansible/inventory/terraform_inventory.py`
3. Run Ansible in **[safe order](ansible/README.md#safest-run-order)** (not numeric sort of all playbooks).

**Argo CD UI (after `07-ingress.yml` + `13-app-deployments.yml`):**  
`https://argocd.alienworkspace.dev` — Cloudflare Tunnel (`group_vars/app_deployments.yml`, `playbooks/20-cloudflared.yml`).

**CI/CD defaults:** GitLab bundled PostgreSQL and Sonar embedded DB on the `ci-cd` VM (`group_vars/ci_cd.yml`); Patroni via **`lb_ip`** remains available when **`apps_postgres_via_lb: true`**.

## Languages & tools

| Layer | Tech |
|-------|------|
| Infrastructure | Terraform (HCL), Proxmox provider |
| Configuration | Ansible, Python (inventory/scripts) |
| CI / quality | GitLab CE, SonarQube (Docker on `ci-cd`) |
| Orchestration | Kubernetes (kubeadm), Helm |
| GitOps | Argo CD, `gitops/` manifests |
| Optional | Go CLI, TypeScript (Pulumi/CDK8s/dashboard) |
