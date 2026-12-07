variable "target_node" {
  type        = string
  description = "Proxmox node name."
}

variable "ubuntu_template" {
  type        = string
  description = "LXC ostemplate path."
}

variable "db_cores" {
  type        = number
  description = "LXC CPU cores."
}

variable "db_ram" {
  type        = number
  description = "LXC RAM in MB."
}

variable "db_disks" {
  type        = map(string)
  description = "LXC rootfs size per node (keys db1, db2, db3). LXC rootfs can only grow."
}

variable "pgbackrest_host_path" {
  type        = string
  description = "Proxmox host directory bind-mounted as mp0 (pgBackRest repo)."
}

variable "pgbackrest_mount_path" {
  type        = string
  description = "Mount point of the pgBackRest bind mount inside the container."
}

variable "lxc_password" {
  type        = string
  sensitive   = true
  description = "Root password for LXC containers."
}

variable "lxc_create_timeout" {
  type        = string
  description = "Timeout for LXC create."
}

variable "db1_ip" {
  type        = string
  description = "db1 IP including CIDR."
}

variable "db2_ip" {
  type        = string
  description = "db2 IP including CIDR."
}

variable "db3_ip" {
  type        = string
  description = "db3 IP including CIDR."
}

variable "az_nets" {
  type = map(object({
    bridge  = string
    gateway = string
  }))
  description = "Effective per-AZ network settings from the vpc module."
}

