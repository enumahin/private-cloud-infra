# Cloud Simulation Terraform Module Set

This Terraform stack is organized as a composable module set for a Proxmox-based cloud simulation:

- `module "vpc"`: Computes effective per-AZ bridge and gateway settings.
- `module "subnet"`: Normalizes host IP outputs for inventory and service wiring.
- `module "database"`: Creates database LXCs (`db1`, `db2`, `db3`) across AZs.
- `module "lb"`: Small LXC **`db-lb`** (hostname) with a static IP for the Ansible **`loadbalancer`** role; starts as front HAProxy to db1–db3 **:5000**, expandable for more services in Ansible.
- `module "instance"`: Creates VM workloads: `k8s-master`, `k8s-worker1`, `ci-cd` (legacy template **`Template`**, 64G) and the cloud-init guests `k8s-worker2`, `observability`, `dhis2` (template **`ubuntu-2404-32g`**); optional `localstack` (`create_localstack_vm`).
- `module "ci_db"`: Unprivileged LXC **`ci-db`** (Postgres for the CI tier, no host mounts), `create_ci_db`.

**Where it runs:** the state lives **on the Proxmox host** in **`/root/terraform`** — sync this directory there and run Terraform there ([RUN_ON_PROXMOX_HOST.md](RUN_ON_PROXMOX_HOST.md)). The repo copy has no state.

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
    ci_db/
    instance/
```

## Root Composition

The root module (`terraform/main.tf`) wires the modules in this order:

1. `vpc` computes effective AZ networking.
2. `subnet` computes canonical/raw IP outputs.
3. `database` creates LXC database nodes using `vpc.az_nets`.
4. `lb` creates the **`db-lb`** LXC using `vpc.az_nets` and depends on `database`.
5. `instance` creates VM nodes using `vpc.az_nets` and depends on `database`.
6. `ci_db` (count `create_ci_db`) creates the **`ci-db`** LXC.

`nexus-server` (CT **109**, 192.168.1.88) is **not** managed: importing it with provider `3.0.2-rc04` plans a destroy/recreate (rootfs storage and network are not read back). A comment in `main.tf` records its spec.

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

- **Inputs**: `target_node`, `vm_template`, `vm_storage`, `k8s_worker_count`, `create_observability_vm`, `create_dhis2_vm`, `create_localstack_vm`, sizing variables (`k8s_worker2_*`, `obs_*`, `dhis2_*` separate from worker1), IPs for the cloud-init guests, `cloudinit_template`, `cloudinit_user`, `cloudinit_ssh_keys`, `cloudinit_nameserver`, `cloudinit_searchdomain`, and `az_nets`
- **Resources**:

| Resource | VMID | Template | Sizing (defaults = live) | Notes |
|----------|------|----------|--------------------------|-------|
| `proxmox_vm_qemu.k8s_master` | 105 | `Template` | 4 GiB / 2 / 68G | serial1 socket |
| `proxmox_vm_qemu.k8s_worker1[0]` | 106 | `Template` | 9 GiB / 2 / 68G | count `k8s_worker_count >= 1` |
| `proxmox_vm_qemu.ci_cd` | 107 | `Template` | 12 GiB / 4 / 240G | |
| `proxmox_vm_qemu.k8s_worker2[0]` | 108 | `ubuntu-2404-32g` | 12 GiB / 2 / 32G | count `k8s_worker_count >= 2`; `.90` |
| `proxmox_vm_qemu.observability[0]` | 110 | `ubuntu-2404-32g` | 6 GiB / 2 / 40G | `create_observability_vm`; `.91` |
| `proxmox_vm_qemu.dhis2[0]` | 111 | `ubuntu-2404-32g` | 6 GiB / 2 / 32G | `create_dhis2_vm`; `.92` |
| `proxmox_vm_qemu.localstack[0]` | — | `Template` | 3 GiB / 2 / 68G | `create_localstack_vm` (default **false**; VM 108 was removed) |

Cloud-init guests set `ipconfig0` (static IP + gateway), `ciuser`, `sshkeys`, nameserver/searchdomain, `virtio-scsi-single`, `balloon = 0`, and a `precondition` that fails the plan if `cloudinit_ssh_keys` is empty. The legacy VMs set **no** `ipconfig0` (their IPs are configured inside the guest) — never add one to them.

### `ci_db`

- **Inputs**: `target_node`, `ubuntu_template`, `lxc_password`, `lxc_create_timeout`, `az_nets`, `ssh_public_keys` (root), `ip`, `ram`, `swap`, `cores`, `disk`
- **Resources**: `proxmox_lxc.ci_db` (hostname **`ci-db`**, unprivileged, nesting, 1 GiB + 512 MiB swap, 2 cores, 8G, `.89`)
- **Outputs**: `ip`

### Root outputs added

`dhis2_ip`, `ci_db_ip`; `localstack_ip` / `localstack_az` are empty unless `create_localstack_vm`.

## State Safety During Refactor

`moved` blocks are included in root `main.tf` to remap state from the old root-level resource addresses to the new module resource addresses. This prevents Terraform from planning unnecessary destroy/recreate operations solely due to the module refactor.

## Live-aligned state and drift policy

The defaults **mirror the guests that are running** (aligned 2026-12-07, confirmed by a plan with **no resource changes**). Rules:

1. **Plan before anything.** On the host, `terraform plan` must report no changes for existing guests. If it does not, fix the code (or tfvars) to match reality — do not apply drift onto live guests.
2. **Resize by hand, then record it.** Changing RAM/CPU on a running VM through Terraform makes the provider **reboot the VM mid-apply** (`automatic_reboot`). Do `qm set <id> --memory/--cores …` + a controlled reboot (drain Kubernetes nodes; a k8s-worker1 reboot seals Vault), then update the variable and confirm the plan is empty.
3. **Disks only grow.** `db_disks` is per node (`db1 60G`, `db2 40G`, `db3 60G`); LXC rootfs cannot shrink.
4. **Ignored attributes** (`lifecycle.ignore_changes`) — set on the live guests but not managed, so an update never pushes config to a running guest:
   - DB LXCs: `mountpoint` (hand-added **`mp0: /srv/pgbackrest → /var/lib/pgbackrest`**), `ostemplate`, `password`, `start`, `features`
   - `db-lb`, `ci-db`: `ostemplate`, `password`, `start`, `features` / `ssh_public_keys`
   - VMs: `tags` (Proxmox stores `" "`)
5. **Create new guests one at a time** with a saved, targeted plan and check it says *1 to add, 0 to change, 0 to destroy*.

Re-create the pgBackRest bind mount after rebuilding a DB LXC: `pct set <vmid> -mp0 /srv/pgbackrest,mp=/var/lib/pgbackrest`.

## Cloud-init template `ubuntu-2404-32g` (VMID 9001)

Stock Ubuntu 24.04 cloud image, 32G disk (clones can only grow), virtio-scsi-single, serial console, cloud-init drive on `ide3`, `ciuser devops`. Rebuild on the Proxmox host:

```bash
mkdir -p /root/images && cd /root/images
curl -fsSLO https://cloud-images.ubuntu.com/noble/current/SHA256SUMS
curl -fsSLO https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img
grep ' \*\?noble-server-cloudimg-amd64.img$' SHA256SUMS | sha256sum -c -
qm create 9001 --name ubuntu-2404-32g --ostype l26 --memory 2048 --cores 2 --cpu host \
  --net0 virtio,bridge=vmbr0 --scsihw virtio-scsi-single --serial0 socket --agent 0 --balloon 0
qm importdisk 9001 noble-server-cloudimg-amd64.img local-lvm --format raw
qm set 9001 --scsi0 local-lvm:vm-9001-disk-0,iothread=1 --ide3 local-lvm:cloudinit --boot order=scsi0 \
  --ciuser devops --sshkeys /root/images/devops_authorized_keys --ipconfig0 ip=dhcp \
  --nameserver "192.168.1.254 8.8.8.8" --searchdomain alienworkspace.dev
qm resize 9001 scsi0 32G
qm template 9001
```

`cloudinit_ssh_keys` (heredoc in `terraform.tfvars` on the host) supplies the `devops` keys of each clone (and root on `ci-db`).

## Adding a guest

1. Add/enable the resource (count flag) and its variables; for VMs use `clone = var.cloudinit_template` and a free IP.
2. Sync to the host, then:

```bash
cd /root/terraform
terraform plan -target='module.instance.proxmox_vm_qemu.dhis2[0]' -out=new.tfplan   # expect 1 to add
terraform apply new.tfplan
```

3. Add the host to `ansible/inventory.ini` and run its playbook(s).

A pending `moved` block blocks targeted plans (*"Moved resource instances excluded by targeting"*) — add the moved address as an extra `-target` (e.g. `module.instance.proxmox_vm_qemu.localstack`).

## Usage

On the Proxmox host (`/root/terraform`, after syncing the code):

```bash
terraform init
terraform validate
terraform plan        # must be empty for existing guests
terraform apply       # only with a plan you have read
terraform apply -refresh-only   # refresh stored outputs (e.g. for dynamic inventory) without touching guests
```

## Ansible integration

- **`ansible/inventory/terraform_inventory.py`** uses **`terraform -chdir=<dir> output -json`** (default `../terraform`, override with **`TF_DIR`**). Host names (e.g. `k8s-master`, **`db-lb`**, `localstack-vm`) and IPs feed **`ansible_host`** and group membership. Output **`lb_ip`** registers host **`db-lb`** in group **`loadbalancer`** and sets **`all` var `lb_ip`**. Observability VM is omitted when `observability_ip` is empty.
- **`group_vars`** under `ansible/group_vars/` (symlink from `ansible/inventory/group_vars`) — e.g. **`k8s`** uses **`k8s_master`** IP for the API advertise address; **`vault_k8s`** defaults to in-cluster Vault (`vault.vault.svc.cluster.local:8200`).
- Default network is single LAN **`192.168.1.0/24`** on **`vmbr0`** (`use_az_bridges = false`). Ensure **`k8s_master_ip`** is reachable on **TCP 6443** from every worker.

