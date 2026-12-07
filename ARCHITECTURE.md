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
| Observability   | Prometheus, Grafana, Loki, Tempo | Observability VM (Docker Compose, `04-observability.yml`); Alloy collectors in K8s ([OBSERVABILITY.md](OBSERVABILITY.md)) |
| Backups         | Proxmox Backup Server         | Proxmox host → USB datastore ([BACKUP_AND_RESTORE.md](BACKUP_AND_RESTORE.md)) |
| Trivy           | Image/VM scanning             | GitLab CI + optional in-cluster  |
| Falco / Tetragon| Runtime security              | K8s (ArgoCD/Helm)                |
| Kyverno / OPA   | Policy                        | K8s (ArgoCD/Helm)                |
| Chaos Mesh      | Chaos experiments             | K8s (ArgoCD/Helm)                |

---

## 4. Workflow (End-to-End)

1. **Terraform** — Apply single-LAN defaults → VMs/LXCs on vmbr0; outputs for Ansible.
2. **Python** — Dynamic inventory reads Terraform outputs (with `az`).
3. **Ansible** — Playbooks in **[ansible/README.md](ansible/README.md#safest-run-order)**: base → K8s → Patroni (`05`) → db-lb (`18`) → app DB bootstrap (`19`) → CI/CD → observability (`04`, VM stack + in-cluster Alloy) → ingress → Argo CD (`13`).
4. **GitLab CI** — Build, test, Trivy, SonarQube; update Git for ArgoCD.
5. **Argo CD** — Installed by **`13-app-deployments.yml`**; syncs **`gitops/`** (Istio, observability, security, chaos, apps).
6. **Observability** — Alloy in the cluster ships logs/metrics/traces to the observability VM (Grafana at `grafana.alienworkspace.dev`). **Istio / Security / Chaos** — in-cluster via GitOps.
7. **Go CLI** — Start/stop LXCs, check DB replication, failover tests.

---

## 5. Resource Allocation (64 GiB Proxmox host)

Host: i5-12400F (6C/12T), **64 GiB** RAM, `local-lvm` LVM-thin pool (~816 GB). Sizes below are the **live** values that Terraform now mirrors (see [terraform/README.md](terraform/README.md)).

| Guest | VMID | Type | RAM | vCPU | Disk | IP |
|-------|------|------|-----|------|------|----|
| k8s-master | 105 | VM | 4 GiB | 2 | 68G | .80 |
| k8s-worker1 | 106 | VM | 9 GiB ¹ | 2 | 68G | .81 |
| k8s-worker2 | 108 | VM (cloud-init) | 12 GiB | 2 | 32G | .90 |
| ci-cd (GitLab + runner) | 107 | VM | 12 GiB | 4 | 240G | .83 |
| observability | 110 | VM (cloud-init) | 6 GiB | 2 | 40G | .91 |
| dhis2 | 111 | VM (cloud-init) | 6 GiB | 2 | 32G | .92 |
| db1 / db2 / db3 | 101–103 | LXC | 2 GiB each | 1 | 60G / 40G / 60G | .85–.87 |
| db-lb | 104 | LXC | 512 MiB | 1 | 8G | .84 |
| nexus-server (not in Terraform) | 109 | LXC | 2 GiB | 1 | 60G | .88 |
| ci-db | 112 | LXC (unprivileged) | 1 GiB + 512 MiB swap | 2 | 8G | .89 |
| **Total allocated** | | | **~58.5 GiB** | | | |

¹ Staged on Proxmox; applies at the worker's next reboot (7120 MB until then).

- VMs have ballooning off, so their RAM is reserved in full; LXC limits are caps (actual use ~3 GiB). Keep ≥4 GiB for the host, NFS and PBS.
- The thin pool is overcommitted by design (virtual sizes > pool). Trim LXCs/pgBackRest periodically (`pct fstrim <id>`, `fstrim /srv/pgbackrest`) and watch `lvs pve/data`.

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
- **Guests**: master + two workers, ci-cd, observability, dhis2 (VMs); db1–3, db-lb, ci-db, nexus-server (LXCs). LocalStack was removed.
- **Observability**: dedicated VM (Grafana/Prometheus/Loki/Tempo) fed by in-cluster Alloy.
- **Backups**: PBS on the host, nightly, to a USB datastore; PostgreSQL PITR via pgBackRest.
