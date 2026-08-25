variable "target_node" {
  type        = string
  description = "Proxmox node name."
}

variable "vm_template" {
  type        = string
  description = "Source VM/template used for full clone."
}

variable "vm_storage" {
  type        = string
  description = "Storage for VM disks and cloud-init."
}

variable "az_nets" {
  type = map(object({
    bridge  = string
    gateway = string
  }))
  description = "Effective per-AZ network settings from the vpc module."
}

variable "k8s_master_ram" {
  type        = number
  description = "k8s-master RAM in MB."
}
variable "k8s_master_cores" {
  type        = number
  description = "k8s-master CPU cores."
}
variable "k8s_master_disk" {
  type        = string
  description = "k8s-master disk size."
}

variable "k8s_worker_ram" {
  type        = number
  description = "k8s-worker RAM in MB."
}
variable "k8s_worker_cores" {
  type        = number
  description = "k8s-worker CPU cores."
}
variable "k8s_worker_disk" {
  type        = string
  description = "k8s-worker disk size."
}

variable "k8s_worker_count" {
  type        = number
  description = "Number of k8s-worker VMs to create (0–2)."
}

variable "create_observability_vm" {
  type        = bool
  description = "When true, create the observability QEMU VM."
}

variable "ci_cd_ram" {
  type        = number
  description = "ci-cd RAM in MB."
}
variable "ci_cd_cores" {
  type        = number
  description = "ci-cd CPU cores."
}
variable "ci_cd_disk" {
  type        = string
  description = "ci-cd disk size."
}

variable "localstack_ram" {
  type        = number
  description = "localstack RAM in MB."
}
variable "localstack_cores" {
  type        = number
  description = "localstack CPU cores."
}
variable "localstack_disk" {
  type        = string
  description = "localstack disk size."
}


variable "obs_ram" {
  type        = number
  description = "observability RAM in MB."
}
variable "obs_cores" {
  type        = number
  description = "observability CPU cores."
}
variable "obs_disk" {
  type        = string
  description = "observability disk size."
}

