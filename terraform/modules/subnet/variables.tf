variable "k8s_master_ip" {
  type        = string
  description = "k8s-master IP including CIDR (e.g. 192.168.10.81/24)."
}

variable "k8s_worker1_ip" {
  type        = string
  description = "k8s-worker1 IP including CIDR."
}

variable "k8s_worker2_ip" {
  type        = string
  description = "k8s-worker2 IP including CIDR."
}

variable "k8s_worker_count" {
  type        = number
  description = "Number of k8s-worker VMs (0–2); filters worker IPs in outputs."
}

variable "ci_cd_ip" {
  type        = string
  description = "ci-cd IP including CIDR."
}

variable "localstack_ip" {
  type        = string
  description = "localstack IP including CIDR."
}

variable "obs_ip" {
  type        = string
  description = "observability IP including CIDR."
}

variable "create_observability_vm" {
  type        = bool
  description = "When false, observability_ip output is empty (in-cluster observability)."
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


variable "create_localstack_vm" {
  type        = bool
  description = "When false, localstack_ip output is empty."
}
