+--------------------------------------------------------------+
|                          Your Mac / Workstation             |
|--------------------------------------------------------------|
| 1. Terraform (HCL)                                           |
|    - Provisions: VMs (K8s, CI/CD, Observability)            |
|    - Provisions: LXCs (DB1, DB2, DB3)                       |
|                                                              |
| 2. Ansible (YAML) + Python Custom Modules                   |
|    - OS setup, Docker, K8s installation                     |
|    - DB setup & replication (Python modules automate config)|
|    - CI/CD / Monitoring stack setup                          |
|                                                              |
| 3. Python Scripts                                            |
|    - Dynamic inventory generation                             |
|    - DB replication checks & automation                      |
|    - API calls to Proxmox / K8s                              |
|                                                              |
| 4. Go CLI Tools                                              |
|    - Manage LXCs (start/stop/recreate)                       |
|    - Monitor DB replication status                           |
|    - Failover testing automation                              |
|                                                              |
| 5. TypeScript (Pulumi / CDK8s / React)                      |
|    - Pulumi: Optional alternative to Terraform for infra     |
|    - CDK8s: Programmatic K8s app deployment                 |
|    - React Dashboard: Monitor VMs, LXCs, DBs, metrics       |
+--------------------------------------------------------------+

+------------------------+         +------------------------+
| Proxmox Host (multi-AZ) | <-----> | AZ1 vmbr10 / AZ2 vmbr11 / AZ3 vmbr12
|------------------------|         |------------------------|
| VMs:                   |         | K8s Master+Worker1+CI (az1), Worker2+Obs (az2)
| - CI/CD VM (az1)       |         +------------------------+
| - Observability (az2)  |
| LXCs: db1(az1), db2(az2), db3(az3)
+------------------------+

See ARCHITECTURE.md for full multi-AZ, GitOps, Istio, observability, security, chaos.

Explanation of the layers:

Terraform → creates all VMs and LXCs (infrastructure).

Ansible + Python modules → configures OS, installs tools, sets up DB replication.

Python scripts → provide automation & dynamic inventory generation.

Go CLI → interactively manage DB LXCs and test replication/failover.

TypeScript → optional Pulumi/CDK8s for infra/app programming; React dashboard to monitor lab.

Project Layout

~/home-lab/
├─ terraform/                   # Provision infrastructure
│   ├─ main.tf
│   ├─ variables.tf
│   └─ outputs.tf
│
├─ ansible/                     # Configure infrastructure
│   ├─ inventory.ini
│   ├─ group_vars/
│   ├─ playbooks/
│   │   ├─ 01-setup.yml
│   │   ├─ 02-k8s.yml
│   │   ├─ 03-ci-cd.yml
│   │   ├─ 04-observability.yml
│   │   └─ 05-databases.yml
│   └─ roles/                   # common, k8s, cicd, observability, postgres_replication
│
├─ python/                       # Python automation scripts & custom Ansible modules
│   ├─ dynamic_inventory.py
│   ├─ check_db_replication.py
│   └─ ansible_modules/
│       └─ postgres_replication.py
│
├─ go/                           # Go CLI for DB/LXC management
│   └─ cmd/
│       └─ main.go
│
├─ gitops/                        # ArgoCD source (cluster + apps)
│   ├─ cluster/                  # argocd, istio, observability, security, chaos
│   └─ apps/                     # demo-api, frontend
└─ typescript/                   # Pulumi/CDK8s scripts & optional dashboard
    ├─ pulumi_infra/
    │   └─ index.ts              # Define VMs/LXCs via Pulumi
    ├─ cdk8s_apps/
    │   └─ main.ts               # Deploy apps to K8s cluster
    └─ dashboard/
        └─ package.json          # React + TypeScript dashboard


**→ Step-by-step execution:** [GETTING_STARTED.md](GETTING_STARTED.md)

**→ Full install/config reference for the team (every playbook, role, and variable area):** [INSTALLATION_AND_CONFIGURATION_GUIDE.md](INSTALLATION_AND_CONFIGURATION_GUIDE.md)

How the workflow works

Terraform → terraform apply → creates VMs and LXCs

Python scripts → generate Ansible inventory dynamically from Terraform outputs or Proxmox API

Ansible → ansible-playbook ... → configures all machines (OS, K8s, DB, CI/CD, monitoring)

Go CLI → lab db start|stop|status [db1|az1|all]; lab replication check; lab az list

TypeScript Pulumi/CDK8s → optionally provision infrastructure programmatically or deploy K8s apps

React dashboard → visualize infrastructure status, DB replication, K8s pods, Prometheus metrics


✅ Result: This gives you a multi-language, fully automated home lab, where you can practice:

Terraform / HCL

Ansible / YAML

Python scripting & Ansible modules

Go CLI development

TypeScript Pulumi/CDK8s + React