output "k8s_master_ip" {
  value = module.subnet.k8s_master_ip
}

output "k8s_worker_ips" {
  value = module.subnet.k8s_worker_ips
}

output "k8s_worker_count" {
  description = "Number of k8s-worker VMs provisioned (see var.k8s_worker_count)"
  value       = var.k8s_worker_count
}

output "ci_cd_ip" {
  value = module.subnet.ci_cd_ip
}

output "observability_ip" {
  value = module.subnet.observability_ip
}

output "localstack_ip" {
  value = module.subnet.localstack_ip
}

output "db_lxc_ips" {
  value = module.subnet.db_lxc_ips
}

output "db_lxc_hostnames" {
  value = module.subnet.db_lxc_hostnames
}

output "k8s_nodes_by_az" {
  value = module.subnet.k8s_nodes_by_az
}

output "db_lxc_by_az" {
  value = module.subnet.db_lxc_by_az
}

output "ci_cd_az" {
  value = module.subnet.ci_cd_az
}

output "observability_az" {
  value = module.subnet.observability_az
}

output "localstack_az" {
  value = var.create_localstack_vm ? "az1" : ""
}

output "postgres_primary_ip" {
  description = "Primary DB IP for replication (db1 in az1)"
  value       = module.subnet.postgres_primary_ip
}

output "lb_ip" {
  description = "Load-balancer LXC (HAProxy; starts with db1–db3:5000); use host:5000 for JDBC URLs"
  value       = module.lb.lb_ip
}

output "dhis2_ip" {
  value = var.create_dhis2_vm ? split("/", var.dhis2_ip)[0] : ""
}

output "ci_db_ip" {
  value = var.create_ci_db ? split("/", var.ci_db_ip)[0] : ""
}
