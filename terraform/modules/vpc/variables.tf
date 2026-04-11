variable "use_multi_az" {
  type        = bool
  description = "When true, use multi-AZ addressing/bridges (vmbr10/11/12)."
}

variable "use_az_bridges" {
  type        = bool
  description = "When true, map each AZ to its dedicated Proxmox bridge (vmbr10/11/12)."
}

variable "use_single_gateway" {
  type        = bool
  description = "When true (and use_az_bridges=true), all AZs use the same gateway."
}

variable "az1_bridge" {
  type        = string
  description = "Proxmox bridge for AZ1."
}

variable "az1_gateway" {
  type        = string
  description = "Gateway for AZ1."
}

variable "az1_cidr" {
  type        = string
  description = "CIDR for AZ1 subnet (simulation only; informational)."
}

variable "az2_bridge" {
  type        = string
  description = "Proxmox bridge for AZ2."
}

variable "az2_gateway" {
  type        = string
  description = "Gateway for AZ2."
}

variable "az2_cidr" {
  type        = string
  description = "CIDR for AZ2 subnet (simulation only; informational)."
}

variable "az3_bridge" {
  type        = string
  description = "Proxmox bridge for AZ3."
}

variable "az3_gateway" {
  type        = string
  description = "Gateway for AZ3."
}

variable "az3_cidr" {
  type        = string
  description = "CIDR for AZ3 subnet (simulation only; informational)."
}

variable "bridge" {
  type        = string
  description = "Legacy single-bridge fallback (e.g. vmbr0)."
}

variable "gateway" {
  type        = string
  description = "Legacy single gateway (e.g. 192.168.0.1)."
}

