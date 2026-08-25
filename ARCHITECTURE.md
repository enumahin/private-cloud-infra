# DevOps Home Lab — Full Architecture Outline (logical Multi-AZ on single LAN)

Single 32GB Proxmox host on LAN **192.168.1.0/24**; logical AZ labels for Patroni / inventory / chaos practice; service mesh, GitOps, in-cluster observability, security, and chaos. All technologies (Terraform, Ansible, GitLab, ArgoCD, Helm, TypeScript, Python, Golang, SonarQube, Istio, etc.) are used and maintained in this project.

---

## 1. Multi-AZ (Availability Zones) Design

### 1.1 Concept

- **One physical Proxmox host**, one L2 network (`vmbr0` / `192.168.1.0/24`).
- **Logical AZs** (`az1` / `az2` / `az3`) are inventory and Kubernetes topology labels — not separate bridges/subnets.
- DB LXCs keep distinct AZ tags for Patroni quorum practice; observability runs **in-cluster** (GitOps), not as a dedicated VM.

### 1.2 Network layout

| Setting | Value |
|---------|--------|
| Bridge | `vmbr0` (`use_az_bridges = false`) |
| Subnet / gateway | `192.168.1.0/24` / `192.168.1.254` |
| Optional | `use_az_bridges = true` + vmbr10/11/12 only if you later need real L3 isolation |

### 1.3 Node Placement

| Resource        | AZ   | IP              | RAM     | Role |
|-----------------|------|-----------------|---------|------|
| k8s-master      | az1  | 192.168.1.80   | 7 GB    | Control plane |
| k8s-worker1     | az1  | 192.168.1.81   | 5 GB    | Only worker (`k8s_worker_count = 1`) |
| localstack      | az1  | 192.168.1.82   | ~2 GB   | Local AWS APIs |
| ci-cd           | az1  | 192.168.1.83   | 12 GB   | GitLab, runner, SonarQube |
| db-lb           | az1  | 192.168.1.84   | 512 MB  | HAProxy → Patroni :5000 |
| db1             | az1  | 192.168.1.85   | 1 GB    | Patroni member |
| db2             | az2  | 192.168.1.86   | 1 GB    | Patroni member |
| db3             | az3  | 192.168.1.87   | 1 GB    | Patroni member |

**Not created:** `k8s-worker2`, `observability` VM (`create_observability_vm = false`). Metrics/logs → `gitops/cluster/observability`.

### 1.4 Kubernetes Integration

- **Node labels** (Ansible or K8s bootstrap):  
  `topology.kubernetes.io/zone=az1`, `topology.kubernetes.io/region=lab`
- **Pod topology spread / anti-affinity** and **Istio** locality use the same labels (useful even on one L2).

### 1.5 Terraform / Ansible / Python

- **Terraform**: `use_az_bridges = false`; IPs and sizing in `variables.tf` / tfvars; outputs feed dynamic inventory.
- **Ansible**: inventory tags `az=az1|az2|az3`; skip `04-observability.yml` unless you enable the optional obs VM.
- **Python**: `terraform_inventory.py` consumes Terraform outputs (including `az`).

---

## 2. Full Project Layout (Current + Target)

```
proxmox-private-cloud/
├── terraform/
│   ├── main.tf              # VMs/LXCs, network & IPs
│   ├── variables.tf         # single-LAN defaults, RAM/CPU/disk
│   └── outputs.tf          # IPs for Ansible/Python
│
├── ansible/
│   ├── inventory.ini       # Static; or use terraform_inventory.py
│   ├── group_vars/
│   │   ├── all.yml
│   │   ├── databases.yml
│   │   ├── k8s.yml
│   │   └── ci_cd.yml
│   ├── playbooks/
│   │   ├── 01-setup.yml … 02-k8s.yml
│   │   ├── 05-databases.yml   # patroni_ha
│   │   ├── 18-loadbalancer.yml, 19-app-postgres-bootstrap.yml
│   │   ├── 03-ci-cd.yml
│   │   ├── 07-ingress.yml, 08-storage.yml, 13-app-deployments.yml
│   │   └── … see ansible/README.md
│   └── roles/
│       ├── common/
│       ├── k8s/
│       ├── cicd/
│       └── patroni_ha/
│
├── python/
│   ├── k8s_node_management.py
│   ├── check_db_replication.py
│   └── ansible_modules/
│       └── postgres_replication.py
│
├── go/
│   └── cmd/
│       └── main.go
│
├── typescript/
│   ├── pulumi_infra/
│   ├── cdk8s_apps/
│   └── dashboard/
│
├── gitops/
│   ├── cluster/
│   │   ├── istio/
│   │   ├── argocd/
│   │   ├── observability/  # Prometheus, Grafana, Loki, Tempo (in-cluster)
│   │   ├── security/
│   │   └── chaos/
│   └── apps/
│
├── README.md
├── DEPLOYMENT_CHECKLIST.md
├── INSTALLATION_AND_CONFIGURATION_GUIDE.md
└── ARCHITECTURE.md
```

See **[README.md](README.md)** for the high-level Mermaid diagram.

---

## 3. Technology Map (Where Each Runs)

| Technology      | Role                          | Where it runs                    |
|-----------------|-------------------------------|----------------------------------|
| Terraform       | Provision VMs/LXCs            | Workstation (or Proxmox host)    |
| Ansible         | OS, K8s, DB, CI/CD, labels    | Workstation / GitLab runner      |
| Python          | Dynamic inventory, scripts    | Workstation / runner             |
| Golang          | CLI: LXC, DB, failover        | Workstation / binary on a VM     |
| GitLab          | Git, CI/CD pipelines          | CI/CD VM                         |
| SonarQube       | SAST / code quality in CI     | CI/CD VM (Docker)                |
| ArgoCD          | GitOps sync                   | Inside K8s cluster               |
| Helm            | Package K8s apps & platform   | Charts in Git → ArgoCD applies   |
| TypeScript      | Pulumi, CDK8s, React UI       | Workstation                      |
| Istio           | Service mesh                  | K8s (ArgoCD/Helm)                |
| Observability   | Prometheus, Grafana, Loki, Tempo | K8s (ArgoCD/Helm)             |
| Trivy           | Image/VM scanning             | GitLab CI + optional in-cluster  |
| Falco / Tetragon| Runtime security              | K8s (ArgoCD/Helm)                |
| Kyverno / OPA   | Policy                        | K8s (ArgoCD/Helm)                |
| Chaos Mesh      | Chaos experiments             | K8s (ArgoCD/Helm)                |

---

## 4. Workflow (End-to-End)

1. **Terraform** — Apply single-LAN defaults → VMs/LXCs on vmbr0; outputs for Ansible.
2. **Python** — Dynamic inventory reads Terraform outputs (with `az`).
3. **Ansible** — Playbooks in **[ansible/README.md](ansible/README.md#safest-run-order)**: base → K8s → Patroni (`05`) → db-lb (`18`) → app DB bootstrap (`19`) → CI/CD → ingress → Argo CD (`13`). Skip `04-observability.yml` (no obs VM).
4. **GitLab CI** — Build, test, Trivy, SonarQube; update Git for ArgoCD.
5. **Argo CD** — Installed by **`13-app-deployments.yml`**; syncs **`gitops/`** (Istio, observability, security, chaos, apps).
6. **Istio / Observability / Security / Chaos** — In-cluster via GitOps.
7. **Go CLI** — Start/stop LXCs, check DB replication, failover tests.

---

## 5. Resource Allocation (32GB Proxmox)

| Component           | RAM (MB) | Notes |
|--------------------|----------|--------|
| Proxmox host       | 32GB     | Total |
| k8s-master         | 7168     | 7 GB |
| k8s-worker1        | 5120     | 5 GB |
| localstack         | 2048     | |
| ci-cd              | 12288    | 12 GB |
| db-lb              | 512      | LXC |
| db1, db2, db3      | 3×1024   | LXC |
| **Guest total**    | ~31 GB   | Tight; host needs buffer — no worker2/obs VM |

- Prefer lean in-cluster observability (single-replica Prometheus/Grafana where acceptable).
- Start SonarQube only when running quality gates if CI-CD RAM is under pressure.

---

## 6. Implementation Order (Suggested)

1. **Terraform**: Single-LAN defaults (`use_az_bridges = false`), IPs `.80–.87`, sizing; outputs for dynamic inventory.
2. **Ansible**: Roles with zone labels; inventory from Terraform or static `inventory.ini`.
3. **GitOps**: `gitops/cluster` + `gitops/apps`; Argo CD via `13-app-deployments.yml`.
4. **Istio / Observability / Security / Chaos**: Helm/manifests under `gitops/cluster/*`.
5. **TypeScript/Go**: Pulumi/CDK8s/dashboard and failover CLI as needed.

---

## 7. Summary

- **Multi-AZ**: Logical labels on one LAN (`192.168.1.0/24` / `vmbr0`); no separate AZ bridges by default.
- **Guests**: master, one worker, localstack, ci-cd, db-lb, db1–3 — no worker2 or observability VM.
- **Observability**: In-cluster via GitOps. All listed technologies remain part of one coherent 32GB-lab workflow.
