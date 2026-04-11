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

variable "db_disk" {
  type        = string
  description = "LXC rootfs disk size."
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

