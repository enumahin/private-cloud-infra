# DevOps Home Lab — Full Architecture Outline (incl. Multi-AZ)

Single 32GB Proxmox host; simulated multi-AZ VPC, service mesh, GitOps, observability, security, and chaos. All technologies (Terraform, Ansible, GitLab, ArgoCD, Helm, TypeScript, Python, Golang, SonarQube, Istio, etc.) are used and maintained in this project.

---

## 1. Multi-AZ (Availability Zones) Design

### 1.1 Concept

- **One physical Proxmox host**, multiple logical “availability zones” via separate bridges/VLANs and subnets.
- K8s nodes and DB LXCs are placed in different AZs so we can practice zone-aware scheduling, failover, and chaos (e.g. “kill AZ2”).

### 1.2 Network / Bridge Layout

| AZ    | Bridge   | Subnet           | Purpose                          |
|-------|----------|------------------|----------------------------------|
| az1   | vmbr10   | 192.168.10.0/24  | K8s master, worker1, db1, CI/CD  |
| az2   | vmbr11   | 192.168.11.0/24  | K8s worker2, db2, observability  |
| az3   | vmbr12   | 192.168.12.0/24  | db3, optional extra worker       |

- **Terraform**: Create `vmbr10`, `vmbr11`, `vmbr12` on Proxmox (or use existing bridges); assign each VM/LXC to the correct bridge and CIDR.
- **Outputs**: Expose per-resource `zone` and IP so Ansible/dynamic inventory can tag hosts (e.g. `az=az1`).

### 1.3 Node Placement (Example)

| Resource        | AZ   | IP (example)    | Role                    |
|-----------------|------|-----------------|-------------------------|
| k8s-master      | az1  | 192.168.10.10   | Control plane           |
| k8s-worker1     | az1  | 192.168.10.11   | Worker                  |
| k8s-worker2     | az2  | 192.168.11.11   | Worker                  |
| ci-cd           | az1  | 192.168.10.20   | GitLab, runner, SonarQube |
| observability   | az2  | 192.168.11.30   | Or in-cluster           |
| db1             | az1  | 192.168.10.40   | PostgreSQL primary      |
| db2             | az2  | 192.168.11.41   | Replica                 |
| db3             | az3  | 192.168.12.42   | Replica                 |

### 1.4 Kubernetes Integration

- **Node labels** (Ansible or K8s bootstrap):  
  `topology.kubernetes.io/zone=az1`, `topology.kubernetes.io/region=lab`
- **Pod topology spread / anti-affinity**:  
  Spread deployments across zones; use `podAntiAffinity` so replicas don’t land in the same AZ.
- **Istio**:  
  Same labels used for locality-based routing and failover.

### 1.5 Terraform / Ansible / Python

- **Terraform**:  
  - Variables per AZ (e.g. `az1_bridge`, `az1_gw`, `az1_cidr`).  
  - Resource definitions use the right `network_bridge` and `ipconfig0` per VM/LXC.  
  - Outputs: `k8s_nodes_by_az`, `db_lxc_ips_by_az`, `k8s_master_ip`, etc. (for dynamic inventory).
- **Ansible**:  
  - `group_vars/databases.yml` (and host_vars) can set `az` from inventory.  
  - K8s role applies node labels from `ansible_host`/group (e.g. `zone: "{{ az }}"`).
- **Python**:  
  - `dynamic_inventry.py` (or a variant) consumes Terraform outputs and can add `az` to host vars so Ansible knows the zone.

---

## 2. Full Project Layout (Current + Target)

```
proxmox-private-cloud/
├── terraform/
│   ├── main.tf              # VMs/LXCs, multi-AZ bridges & IPs
│   ├── variables.tf         # AZs, bridge, CIDRs, RAM/CPU/disk
│   └── outputs.tf          # IPs per AZ, for Ansible/Python
│
├── ansible/
│   ├── inventory.ini       # Static; or use dynamic_inventry.py
│   ├── group_vars/
│   │   ├── all.yml
│   │   ├── databases.yml   # postgres_primary_host, az, etc.
│   │   ├── k8s.yml         # zone labels, kubeadm args
│   │   ├── ci_cd.yml
│   │   └── observability.yml
│   ├── playbooks/
│   │   ├── 01-setup.yml     # → roles/common
│   │   ├── 02-k8s.yml      # → roles/k8s (with AZ labels)
│   │   ├── 03-ci-cd.yml    # → roles/cicd (GitLab, SonarQube)
│   │   ├── 04-observability.yml  # → roles/observability (or in-cluster)
│   │   └── 05-databases.yml # → roles/postgres_replication
│   └── roles/
│       ├── common/
│       ├── k8s/            # Install K8s, set topology.kubernetes.io/zone
│       ├── cicd/            # GitLab, runner, SonarQube
│       ├── observability/
│       └── postgres_replication/
│
├── python/
│   ├── dynamic_inventry.py  # Terraform outputs → Ansible JSON (with AZ)
│   ├── k8s_node_management.py
│   ├── check_db_replication.py
│   └── ansible_modules/
│       └── postgres_replication.py
│
├── go/
│   └── cmd/
│       └── main.go         # LXC/DB start/stop, replication check, failover
│
├── typescript/
│   ├── pulumi_infra/        # Optional Pulumi alternative to Terraform
│   │   └── index.ts
│   ├── cdk8s_apps/         # K8s app manifests (consumed by ArgoCD)
│   │   └── main.ts
│   └── dashboard/          # React dashboard (VMs, LXCs, DBs, metrics)
│       ├── src/
│       └── package.json
│
├── gitops/                  # GitOps repo root (or subdir) for ArgoCD
│   ├── cluster/
│   │   ├── istio/          # Helm/Istio
│   │   ├── argocd/         # Bootstrap ArgoCD
│   │   ├── observability/  # Prometheus, Grafana, Loki, Tempo
│   │   ├── security/       # Falco, Kyverno, Trivy cron
│   │   └── chaos/          # Chaos Mesh or Litmus
│   └── apps/
│       ├── demo-api/
│       └── frontend/
│
├── README.md
├── CODE_AUTOMATION.md
└── ARCHITECTURE.md         # This file
```

---

## 3. Technology Map (Where Each Runs)

| Technology      | Role                          | Where it runs                    |
|-----------------|-------------------------------|----------------------------------|
| Terraform       | Provision VMs/LXCs, AZ nets   | Workstation (or small CI VM)     |
| Ansible         | OS, K8s, DB, CI/CD, labels    | Workstation / GitLab runner      |
| Python          | Dynamic inventory, scripts    | Workstation / runner             |
| Golang          | CLI: LXC, DB, failover        | Workstation / binary on a VM     |
| GitLab          | Git, CI/CD pipelines          | CI/CD VM (az1) or in-cluster     |
| SonarQube       | SAST / code quality in CI     | CI/CD VM (Docker) or in-cluster  |
| ArgoCD          | GitOps sync (Helm/Kustomize)  | Inside K8s cluster               |
| Helm            | Package K8s apps & platform   | Charts in Git → ArgoCD applies   |
| TypeScript      | Pulumi, CDK8s, React UI      | Workstation; ArgoCD can use CDK8s output |
| Istio           | Service mesh                  | K8s (ArgoCD/Helm)                |
| Observability   | Prometheus, Grafana, Loki, Tempo | K8s (ArgoCD/Helm)            |
| Trivy           | Image/VM scanning             | GitLab CI + optional in-cluster  |
| Falco / Tetragon| Runtime security              | K8s (ArgoCD/Helm)                |
| Kyverno / OPA   | Policy                        | K8s (ArgoCD/Helm)                |
| Chaos Mesh      | Chaos experiments             | K8s (ArgoCD/Helm)                |

---

## 4. Workflow (End-to-End)

1. **Terraform**  
   Apply with multi-AZ variables → VMs/LXCs on correct bridges and IPs; outputs for Ansible.
2. **Python**  
   Dynamic inventory reads Terraform outputs → Ansible inventory including `az` (and optional host groups per AZ).
3. **Ansible**  
   Playbooks/roles: common → k8s (with zone labels) → ci-cd (GitLab, SonarQube) → observability → databases.
4. **GitLab CI**  
   On push: build, test, Trivy scan, SonarQube; push images, update Git (e.g. image tag) for ArgoCD.
5. **ArgoCD**  
   Watches `gitops/` (or same repo); syncs cluster (Istio, observability, security, chaos) and apps.
6. **Istio**  
   Mesh policies, mTLS, canary; observability and chaos experiments use mesh metrics.
7. **Observability**  
   Prometheus/Grafana/Loki (and Tempo) observe cluster + Istio + DB exporters.
8. **Security**  
   Trivy in CI; Falco/Tetragon and Kyverno in cluster; optional kube-bench/kube-hunter.
9. **Chaos**  
   Chaos Mesh (or Litmus) runs experiments (pod kill, network delay, AZ failure simulation).
10. **Go CLI**  
    Start/stop LXCs, check DB replication, trigger failover tests.

---

## 5. Resource Allocation (32GB Proxmox)

| Component           | RAM (MB) | Notes                          |
|--------------------|----------|--------------------------------|
| Proxmox host       | 32GB     | Total                          |
| k8s-master         | 3072     | az1                            |
| k8s-worker1        | 4096     | az1                            |
| k8s-worker2        | 4096     | az2                            |
| ci-cd (GitLab+SonarQube) | 4096 | az1                    |
| observability      | 2048     | az2 or in-cluster to save RAM  |
| db1, db2, db3 (LXC)| 3×1024   | az1, az2, az3                  |
| **Total (example)**| ~22GB   | Leaves buffer; scale down if needed |

- Use **k3s** (or microk8s) to reduce control-plane footprint.
- Istio **minimal** profile; single replica Prometheus/Grafana where acceptable.
- Start SonarQube only when running quality gates to save RAM.

---

## 6. Implementation Order (Suggested)

1. **Terraform**: Add AZ variables, bridges, and per-AZ IPs; update outputs for dynamic inventory.
2. **Ansible**: Refactor playbooks to roles (common, k8s with zone labels, cicd, observability); keep postgres_replication; add `az` to group_vars/host_vars from inventory.
3. **Python**: Extend dynamic inventory to include `az` and optional per-AZ groups from Terraform outputs.
4. **GitOps layout**: Create `gitops/cluster` and `gitops/apps`; add ArgoCD app-of-apps or single app for bootstrap.
5. **ArgoCD**: Install via Ansible or Helm; point at `gitops/` repo (or this repo path).
6. **Istio**: Add Helm chart to `gitops/cluster/istio`; enable in mesh namespace and demo app.
7. **Observability**: Add Prometheus/Grafana/Loki (and optionally Tempo) under `gitops/cluster/observability`.
8. **Security**: Trivy in GitLab CI; Falco/Kyverno in `gitops/cluster/security`.
9. **Chaos**: Chaos Mesh (or Litmus) in `gitops/cluster/chaos`; add 1–2 experiments (e.g. pod kill, AZ failure).
10. **TypeScript/React**: Implement Pulumi/CDK8s and dashboard as needed; wire CDK8s output into GitOps.
11. **Go CLI**: Extend for AZ-aware LXC/DB operations and failover tests.

---

## 7. Summary

- **Multi-AZ**: Simulated with separate bridges/subnets; Terraform places nodes per AZ; Ansible/K8s set `topology.kubernetes.io/zone`; spread and chaos use these labels.
- **All listed technologies** (GitLab, ArgoCD, Terraform, TypeScript, Python, Golang, Ansible, Helm, SonarQube, Istio, observability, security, chaos) are part of one coherent layout and workflow, runnable on a 32GB Proxmox server with phased/lightweight options where needed.
