# Token auth: use pm_api_token_id (format "root@pam!tokenid") + pm_api_token_secret.
# Password auth: use pm_user + pm_password. If token is set, it takes precedence.
# Debug/trace for troubleshooting "Still creating...", pm_parallel, guest-agent (see e.g. GH #922).
provider "proxmox" {
  pm_api_url          = var.pm_api_url
  pm_tls_insecure     = var.pm_tls_insecure
  pm_api_token_id     = var.pm_api_token_id != "" ? var.pm_api_token_id : null
  pm_api_token_secret = var.pm_api_token_secret != "" ? var.pm_api_token_secret : null

  # Force sequential VM create; parallel clone can deadlock or never send clone POST (see GH #1005, #1159, #1348).
  pm_parallel = 1

  pm_debug      = true
  pm_log_file   = "terraform-provider-proxmox.log"
  pm_log_enable = true
  pm_log_levels = {
    _default    = "debug"
    _capturelog = ""
  }
}

module "vpc" {
  source = "./modules/vpc"

  use_multi_az       = var.use_multi_az
  use_az_bridges     = var.use_az_bridges
  use_single_gateway = var.use_single_gateway

  az1_bridge  = var.az1_bridge
  az1_gateway = var.az1_gateway
  az1_cidr    = var.az1_cidr

  az2_bridge  = var.az2_bridge
  az2_gateway = var.az2_gateway
  az2_cidr    = var.az2_cidr

  az3_bridge  = var.az3_bridge
  az3_gateway = var.az3_gateway
  az3_cidr    = var.az3_cidr

  bridge  = var.bridge
  gateway = var.gateway
}

module "subnet" {
  source = "./modules/subnet"

  k8s_master_ip    = var.k8s_master_ip
  k8s_worker1_ip   = var.k8s_worker1_ip
  k8s_worker2_ip   = var.k8s_worker2_ip
  k8s_worker_count = var.k8s_worker_count

  ci_cd_ip      = var.ci_cd_ip
  obs_ip        = var.obs_ip
  localstack_ip = var.localstack_ip

  create_localstack_vm = var.create_localstack_vm

  create_observability_vm = var.create_observability_vm

  db1_ip = var.db1_ip
  db2_ip = var.db2_ip
  db3_ip = var.db3_ip
}

module "database" {
  source = "./modules/database"

  target_node     = var.target_node
  ubuntu_template = var.ubuntu_template
  db_cores        = var.db_cores
  db_ram          = var.db_ram
  db_disks        = var.db_disks

  pgbackrest_host_path  = var.db_pgbackrest_host_path
  pgbackrest_mount_path = var.db_pgbackrest_mount_path
  lxc_password          = var.lxc_password
  lxc_create_timeout    = var.lxc_create_timeout

  db1_ip = var.db1_ip
  db2_ip = var.db2_ip
  db3_ip = var.db3_ip

  az_nets = module.vpc.az_nets
}

module "lb" {
  source = "./modules/lb"

  target_node        = var.target_node
  ubuntu_template    = var.ubuntu_template
  lxc_password       = var.lxc_password
  lxc_create_timeout = var.lxc_create_timeout

  az_nets  = module.vpc.az_nets
  lb_ip    = var.lb_ip
  lb_az    = var.lb_az
  lb_cores = var.lb_cores
  lb_ram   = var.lb_ram
  lb_disk  = var.lb_disk

  depends_on = [module.database]
}

module "instance" {
  source = "./modules/instance"

  target_node = var.target_node
  vm_template = var.vm_template
  vm_storage  = var.vm_storage
  az_nets     = module.vpc.az_nets

  k8s_master_ram   = var.k8s_master_ram
  k8s_master_cores = var.k8s_master_cores
  k8s_master_disk  = var.k8s_master_disk

  k8s_worker_ram   = var.k8s_worker_ram
  k8s_worker_cores = var.k8s_worker_cores
  k8s_worker_disk  = var.k8s_worker_disk
  k8s_worker_count = var.k8s_worker_count

  create_observability_vm = var.create_observability_vm

  ci_cd_ram   = var.ci_cd_ram
  ci_cd_cores = var.ci_cd_cores
  ci_cd_disk  = var.ci_cd_disk

  create_localstack_vm = var.create_localstack_vm
  localstack_ram       = var.localstack_ram
  localstack_cores     = var.localstack_cores
  localstack_disk      = var.localstack_disk

  obs_ram   = var.obs_ram
  obs_cores = var.obs_cores
  obs_disk  = var.obs_disk
  obs_ip    = var.obs_ip

  cloudinit_template     = var.cloudinit_template
  cloudinit_user         = var.cloudinit_user
  cloudinit_ssh_keys     = var.cloudinit_ssh_keys
  cloudinit_nameserver   = var.cloudinit_nameserver
  cloudinit_searchdomain = var.cloudinit_searchdomain

  k8s_worker2_ip    = var.k8s_worker2_ip
  k8s_worker2_ram   = var.k8s_worker2_ram
  k8s_worker2_cores = var.k8s_worker2_cores
  k8s_worker2_disk  = var.k8s_worker2_disk

  create_dhis2_vm = var.create_dhis2_vm
  dhis2_ip        = var.dhis2_ip
  dhis2_ram       = var.dhis2_ram
  dhis2_cores     = var.dhis2_cores
  dhis2_disk      = var.dhis2_disk

  # Matches the previous root-module behavior where VMs ultimately waited for DB LXCs.
  depends_on = [module.database]
}

# CI database LXC (unprivileged, no mounts) for the GitLab/CI tier.
module "ci_db" {
  source = "./modules/ci_db"
  count  = var.create_ci_db ? 1 : 0

  target_node        = var.target_node
  ubuntu_template    = var.ubuntu_template
  lxc_password       = var.lxc_password
  lxc_create_timeout = var.lxc_create_timeout
  az_nets            = module.vpc.az_nets
  ssh_public_keys    = var.cloudinit_ssh_keys

  ip    = var.ci_db_ip
  ram   = var.ci_db_ram
  swap  = var.ci_db_swap
  cores = var.ci_db_cores
  disk  = var.ci_db_disk
}

# NOT managed here: nexus-server LXC (VMID 109, 192.168.1.88, 1 core / 2 GiB / 60G, unprivileged).
# Telmate 3.0.2-rc04 does not read back rootfs storage / network on LXC import, so an import
# plans a destroy+recreate of the CT. Leave it unmanaged until the provider is upgraded.

# Preserve state addresses after modular refactor.
moved {
  from = proxmox_lxc.db1
  to   = module.database.proxmox_lxc.db1
}

moved {
  from = proxmox_lxc.db2
  to   = module.database.proxmox_lxc.db2
}

moved {
  from = proxmox_lxc.db3
  to   = module.database.proxmox_lxc.db3
}

moved {
  from = proxmox_vm_qemu.k8s_master
  to   = module.instance.proxmox_vm_qemu.k8s_master
}

# Chain: root → module (pre-count) → module[0] after count was added.
moved {
  from = proxmox_vm_qemu.k8s_worker1
  to   = module.instance.proxmox_vm_qemu.k8s_worker1
}

moved {
  from = module.instance.proxmox_vm_qemu.k8s_worker1
  to   = module.instance.proxmox_vm_qemu.k8s_worker1[0]
}

moved {
  from = proxmox_vm_qemu.k8s_worker2
  to   = module.instance.proxmox_vm_qemu.k8s_worker2
}

moved {
  from = module.instance.proxmox_vm_qemu.k8s_worker2
  to   = module.instance.proxmox_vm_qemu.k8s_worker2[0]
}

moved {
  from = proxmox_vm_qemu.ci_cd
  to   = module.instance.proxmox_vm_qemu.ci_cd
}

moved {
  from = proxmox_vm_qemu.observability
  to   = module.instance.proxmox_vm_qemu.observability
}

moved {
  from = module.instance.proxmox_vm_qemu.observability
  to   = module.instance.proxmox_vm_qemu.observability[0]
}

# Renamed module db_lb → lb and resource proxmox_lxc.db_lb → lb (general-purpose LB LXC).
moved {
  from = module.db_lb.proxmox_lxc.db_lb
  to   = module.lb.proxmox_lxc.lb
}

# localstack became optional (count) when VMID 108 was removed from Proxmox.
moved {
  from = module.instance.proxmox_vm_qemu.localstack
  to   = module.instance.proxmox_vm_qemu.localstack[0]
}
