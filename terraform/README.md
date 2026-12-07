# Cloud Simulation Terraform Module Set

This Terraform stack is organized as a composable module set for a Proxmox-based cloud simulation:

- `module "vpc"`: Computes effective per-AZ bridge and gateway settings.
- `module "subnet"`: Normalizes host IP outputs for inventory and service wiring.
- `module "database"`: Creates database LXCs (`db1`, `db2`, `db3`) across AZs.
- `module "lb"`: Small LXC **`db-lb`** (hostname) with a static IP for the Ansible **`loadbalancer`** role; starts as front HAProxy to db1–db3 **:5000**, expandable for more services in Ansible.
- `module "instance"`: Creates VM workloads (`k8s-master`, workers, `ci-cd`; optional `localstack` (`create_localstack_vm`) and `observability`).

## Layout

```text
terraform/
  main.tf
  variables.tf
  outputs.tf
  versions.tf
  modules/
    vpc/
    subnet/
    database/
    lb/
    instance/
```

## Root Composition

The root module (`terraform/main.tf`) wires the modules in this order:

1. `vpc` computes effective AZ networking.
2. `subnet` computes canonical/raw IP outputs.
3. `database` creates LXC database nodes using `vpc.az_nets`.
4. `lb` creates the **`db-lb`** LXC using `vpc.az_nets` and depends on `database`.
5. `instance` creates VM nodes using `vpc.az_nets` and depends on `database`.

## Module Contracts

### `vpc`

- **Inputs**: `use_multi_az`, `use_az_bridges`, `use_single_gateway`, `az*_bridge`, `az*_gateway`, `az*_cidr`, `bridge`, `gateway`
- **Outputs**: `az_nets` map with keys `az1`, `az2`, `az3`, each containing:
  - `bridge`
  - `gateway`

### `subnet`

- **Inputs**: `k8s_master_ip`, `k8s_worker1_ip`, `k8s_worker2_ip`, `k8s_worker_count`, `ci_cd_ip`, `localstack_ip`, `obs_ip`, `create_observability_vm`, `db1_ip`, `db2_ip`, `db3_ip`
- **Outputs**:
  - `k8s_master_ip`
  - `k8s_worker_ips`
  - `ci_cd_ip`
  - `observability_ip`
  - `db_lxc_ips`
  - `db_lxc_hostnames`
  - `k8s_nodes_by_az`
  - `db_lxc_by_az`
  - `ci_cd_az`
  - `observability_az`
  - `postgres_primary_ip`

### `database`

- **Inputs**: `target_node`, `ubuntu_template`, `db_cores`, `db_ram`, `db_disks` (per node), `pgbackrest_host_path`, `pgbackrest_mount_path`, `lxc_password`, `lxc_create_timeout`, `db1_ip`, `db2_ip`, `db3_ip`, `az_nets`
- **Resources**: `proxmox_lxc.db1`, `proxmox_lxc.db2`, `proxmox_lxc.db3`
- **Outputs**: `db1_lxc_id`, `db2_lxc_id`, `db3_lxc_id`

### `lb`

- **Inputs**: `target_node`, `ubuntu_template`, `lxc_password`, `lxc_create_timeout`, `az_nets`, `lb_ip`, `lb_az`, `lb_cores`, `lb_ram`, `lb_disk`
- **Provider**: `versions.tf` pins **`telmate/proxmox`** (same as **`database`** / **`instance`**); required so Terraform does not default to `hashicorp/proxmox`.
- **Resources**: `proxmox_lxc.lb` (container hostname **`db-lb`**)
- **Outputs**: `lb_lxc_id`, `lb_ip` (no CIDR; for Ansible **`ansible_host`**)

### `instance`

- **Inputs**: `target_node`, `vm_template`, `vm_storage`, `k8s_worker_count`, `create_observability_vm`, sizing variables, and `az_nets`
- **Resources**:
  - `proxmox_vm_qemu.k8s_master`
  - `proxmox_vm_qemu.k8s_worker1` (count: `k8s_worker_count >= 1`; default count = 1)
  - `proxmox_vm_qemu.k8s_worker2` (count: `k8s_worker_count >= 2`)
  - `proxmox_vm_qemu.ci_cd`
  - `proxmox_vm_qemu.localstack[0]` (only when `create_localstack_vm = true`)
  - `proxmox_vm_qemu.observability` (count: `create_observability_vm`; default false)

## State Safety During Refactor

`moved` blocks are included in root `main.tf` to remap state from the old root-level resource addresses to the new module resource addresses. This prevents Terraform from planning unnecessary destroy/recreate operations solely due to the module refactor.

## Usage

From the `terraform/` directory:

```bash
terraform init
terraform validate
terraform plan
terraform apply
```

## Ansible integration

- **`ansible/inventory/terraform_inventory.py`** uses **`terraform -chdir=<dir> output -json`** (default `../terraform`, override with **`TF_DIR`**). Host names (e.g. `k8s-master`, **`db-lb`**, `localstack-vm`) and IPs feed **`ansible_host`** and group membership. Output **`lb_ip`** registers host **`db-lb`** in group **`loadbalancer`** and sets **`all` var `lb_ip`**. Observability VM is omitted when `observability_ip` is empty.
- **`group_vars`** under `ansible/group_vars/` (symlink from `ansible/inventory/group_vars`) — e.g. **`k8s`** uses **`k8s_master`** IP for the API advertise address; **`vault_k8s`** defaults to in-cluster Vault (`vault.vault.svc.cluster.local:8200`).
- Default network is single LAN **`192.168.1.0/24`** on **`vmbr0`** (`use_az_bridges = false`). Ensure **`k8s_master_ip`** is reachable on **TCP 6443** from every worker.

