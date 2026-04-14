output "lb_lxc_id" {
  value = proxmox_lxc.lb.id
}

output "lb_ip" {
  description = "Address without CIDR for Ansible"
  value       = split("/", var.lb_ip)[0]
}
