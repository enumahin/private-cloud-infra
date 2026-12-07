variable "target_node" {
  type = string
}

variable "ubuntu_template" {
  type = string
}

variable "lxc_password" {
  type      = string
  sensitive = true
}

variable "lxc_create_timeout" {
  type = string
}

variable "ssh_public_keys" {
  type        = string
  description = "authorized_keys for root (Ansible bootstrap)."
}

variable "az_nets" {
  type = map(object({
    bridge  = string
    gateway = string
  }))
}

variable "az" {
  type    = string
  default = "az1"
}

variable "ip" {
  type = string
}

variable "ram" {
  type = number
}

variable "swap" {
  type = number
}

variable "cores" {
  type = number
}

variable "disk" {
  type = string
}
