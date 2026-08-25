# ------------------------------------------------------------------------------
# Proxmox access
# Two auth methods (use one):
# 1) API token (recommended): pm_api_token_id must be "user@realm!tokenid" (e.g. root@pam!terraform)
# 2) Password: pm_user (e.g. root@pam) + pm_password
# Any variable can be set via TF_VAR_<name>; see env.example.
# ------------------------------------------------------------------------------
variable "pm_api_url" {
  default     = "https://127.0.0.1:8006/api2/json"
  description = "Proxmox API URL; override with TF_VAR_pm_api_url"
}
variable "pm_api_token_id" {
  default     = "root@pam!Terraform"
  sensitive   = true
  description = "API token ID in format user@realm!tokenid (e.g. root@pam!terraform); required if using token auth"
}
variable "pm_api_token_secret" {
  default     = "b9fa6c26-6e40-44e5-b907-56b9ee0fcf42"
  sensitive   = true
  description = "API token secret; use with pm_api_token_id"
}

variable "pm_tls_insecure" {
  default     = true
  description = "Allow insecure TLS; override with TF_VAR_pm_tls_insecure"
}

# LXC container template: must be a vztmpl path (e.g. from Datacenter → storage → local → CT Templates).
# Use "Template" only for QEMU clone; for LXC use e.g. local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst
variable "ubuntu_template" {
  default     = "local:vztmpl/ubuntu-24.04-standard_24.04-2_amd64.tar.zst"
  description = "LXC ostemplate path (storage:vztmpl/file.tar.zst); not the QEMU VM template name"
}

# Proxmox node name (e.g. "server"; required by provider — ls /etc/pve/nodes/)
variable "target_node" {
  default     = "server"
  description = "Proxmox node to create VMs/LXCs on; override with TF_VAR_target_node"
}

# VM disk storage (e.g. local-lvm); matches Proxmox UI "Storage" on Disks tab
variable "vm_storage" {
  default     = "local-lvm"
  description = "Storage for VM disks"
}

# VM CPU type (Proxmox UI: CPU → Type); e.g. x86-64-v2-AES for AES-NI
variable "vm_cpu_type" {
  default     = "x86-64-v2-AES"
  description = "CPU type for QEMU VMs"
}

# LXC root password (required by provider for creation)
variable "lxc_password" {
  default     = "changeme"
  sensitive   = true
  description = "Root password for LXC containers; set TF_VAR_lxc_password or in tfvars"
}

# Create QEMU VMs by full-cloning a template (vm_use_clone=true) or from ISO (vm_use_clone=false).
# When true: use vm_template and full_clone; clone gets template disk (provider clone path can hang; use ISO if it does).
# When false: create from vm_iso and disk block (disk size from k8s_*_disk, ci_cd_disk, obs_disk). Requires vm_iso on Proxmox.
# Memory and CPU are always applied from Terraform for both modes.
variable "vm_use_clone" {
  default     = true
  description = "If true, create VMs by full-cloning vm_template; if false, create from vm_iso"
}
variable "vm_template" {
  default     = "Template"
  description = "Source VM/template name for full clone (case-sensitive); required when vm_use_clone=true"
}

# ------------------------------------------------------------------------------
# Network: single LAN 192.168.1.0/24 on vmbr0 (default).
# Optional multi-bridge AZs: set use_az_bridges=true and create vmbr10/11/12.
# Logical AZ labels (az1/az2/az3) remain for inventory / Patroni placement.
# ------------------------------------------------------------------------------
variable "az1_bridge" { default = "vmbr10" }
variable "az1_gateway" { default = "192.168.1.254" }
variable "az1_cidr" { default = "192.168.1.0/24" }

variable "az2_bridge" { default = "vmbr11" }
variable "az2_gateway" { default = "192.168.1.254" }
variable "az2_cidr" { default = "192.168.1.0/24" }

variable "az3_bridge" { default = "vmbr12" }
variable "az3_gateway" { default = "192.168.1.254" }
variable "az3_cidr" { default = "192.168.1.0/24" }

variable "bridge" { default = "vmbr0" }
variable "gateway" { default = "192.168.1.254" }
# When true, use vmbr10/11/12 and per-AZ gateways (you must create those bridges on the host).
# When false, all AZs use var.bridge (vmbr0) and var.gateway — recommended for single LAN.
variable "use_az_bridges" { default = false }
# When true, all AZs use var.gateway instead of per-AZ gateways (only if use_az_bridges=true)
variable "use_single_gateway" { default = false }

# ------------------------------------------------------------------------------
# Node IPs (single LAN 192.168.1.0/24)
# ------------------------------------------------------------------------------
variable "k8s_master_ip" { default = "192.168.1.80/24" }
variable "k8s_worker1_ip" { default = "192.168.1.81/24" }
variable "k8s_worker_count" {
  type        = number
  default     = 1
  description = "Number of k8s-worker QEMU VMs to create (0–2). Default 1 (worker1 only)."
  validation {
    condition     = var.k8s_worker_count >= 0 && var.k8s_worker_count <= 2
    error_message = "k8s_worker_count must be between 0 and 2 (one resource per worker slot)."
  }
}
variable "localstack_ip" { default = "192.168.1.82/24" }
variable "ci_cd_ip" { default = "192.168.1.83/24" }
variable "k8s_worker2_ip" {
  default     = "192.168.1.90/24"
  description = "Only used when k8s_worker_count >= 2; unused IP reserved to avoid collisions."
}
variable "create_observability_vm" {
  type        = bool
  default     = false
  description = "When false (default), skip the observability QEMU VM; use in-cluster GitOps observability instead."
}
variable "obs_ip" {
  default     = "192.168.1.91/24"
  description = "Only used when create_observability_vm=true; reserved IP to avoid collisions when disabled."
}
variable "db1_ip" { default = "192.168.1.85/24" }
variable "db2_ip" { default = "192.168.1.86/24" }
variable "db3_ip" { default = "192.168.1.87/24" }

# General-purpose HAProxy LXC (Ansible `loadbalancer`; starts with DB backends). Must not collide with other static IPs.
variable "lb_ip" {
  default     = "192.168.1.84/24"
  description = "load-balancer CT address (CIDR); hostname db-lb; apps use host:5000 for Postgres via Patroni initially"
}
variable "lb_az" {
  default     = "az1"
  description = "Attach lb LXC to az1|az2|az3 bridge from vpc.az_nets"
}
variable "lb_ram" {
  default     = 512
  description = "lb LXC RAM (MB)"
}
variable "lb_cores" {
  default     = 1
  description = "lb LXC CPU cores"
}
variable "lb_disk" {
  default     = "8G"
  description = "lb LXC rootfs size"
}

# ------------------------------------------------------------------------------
# RAM & CPU (QEMU VMs: 3 GB / 3072 MB each)
# ------------------------------------------------------------------------------
variable "k8s_master_ram" { default = 3072 } # MB (3 GB)
variable "k8s_worker_ram" { default = 3072 } # MB (3 GB)
variable "ci_cd_ram" { default = 3072 }      # MB (3 GB)
variable "obs_ram" { default = 3072 }        # MB (3 GB)
variable "localstack_ram" { default = 3072 } # MB (3 GB)
variable "db_ram" { default = 1024 }         # LXC (not a QEMU VM)

variable "k8s_master_cores" { default = 2 }
variable "k8s_worker_cores" { default = 2 }
variable "ci_cd_cores" { default = 2 }
variable "obs_cores" { default = 2 }
variable "localstack_cores" { default = 2 }
variable "db_cores" { default = 2 }

# Disk sizes (QEMU VMs: minimum 68G)
variable "k8s_master_disk" { default = "68G" }
variable "k8s_worker_disk" { default = "68G" }
variable "ci_cd_disk" { default = "120G" }
variable "obs_disk" { default = "100G" }
variable "localstack_disk" { default = "68G" }
variable "db_disk" { default = "20G" } # LXC rootfs (not a QEMU VM)

# Use multi-AZ bridges (set false to keep single bridge)
variable "use_multi_az" { default = true }

# Create timeouts: fail after this instead of hanging (e.g. "10m"). Lower to fail faster when debugging.
variable "vm_create_timeout" {
  default     = "10m"
  description = "Timeout for QEMU VM create; use e.g. 5m to fail faster when provider hangs"
}
variable "lxc_create_timeout" {
  default     = "5m"
  description = "Timeout for LXC create; LXCs usually complete in ~1 min"
}
