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

variable "az_nets" {
  type = map(object({
    bridge  = string
    gateway = string
  }))
}

variable "lb_ip" {
  type        = string
  description = "Static IP with CIDR, e.g. 192.168.11.89/24"
}

variable "lb_az" {
  type        = string
  description = "Which AZ bridge to attach (az1|az2|az3)"
  default     = "az1"
}

variable "lb_cores" {
  type    = number
  default = 1
}

variable "lb_ram" {
  type        = number
  description = "Memory MB"
  default     = 512
}

variable "lb_disk" {
  type    = string
  default = "8G"
}
