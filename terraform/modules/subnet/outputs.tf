# Raw IPs (for Ansible / dynamic inventory)
output "k8s_master_ip" {
  value = local.k8s_master_ip_raw
}

output "k8s_worker_ips" {
  value = [local.k8s_worker1_ip_raw, local.k8s_worker2_ip_raw]
}

output "ci_cd_ip" {
  value = local.ci_cd_ip_raw
}

output "observability_ip" {
  value = local.obs_ip_raw
}

output "localstack_ip" {
  value = local.localstack_ip_raw
}

output "db_lxc_ips" {
  value = [local.db1_ip_raw, local.db2_ip_raw, local.db3_ip_raw]
}

output "db_lxc_hostnames" {
  value = ["db1", "db2", "db3"]
}

# Multi-AZ: per-resource zone and IP for Ansible dynamic inventory
output "k8s_nodes_by_az" {
  value = {
    az1 = [
      { name = "k8s-master", ip = local.k8s_master_ip_raw, role = "master" },
      { name = "k8s-worker1", ip = local.k8s_worker1_ip_raw, role = "worker" }
    ]
    az2 = [
      { name = "k8s-worker2", ip = local.k8s_worker2_ip_raw, role = "worker" }
    ]
  }
}

output "db_lxc_by_az" {
  value = {
    az1 = { hostname = "db1", ip = local.db1_ip_raw }
    az2 = { hostname = "db2", ip = local.db2_ip_raw }
    az3 = { hostname = "db3", ip = local.db3_ip_raw }
  }
}

output "ci_cd_az" {
  value = "az1"
}

output "observability_az" {
  value = "az2"
}

output "postgres_primary_ip" {
  description = "Primary DB IP for replication (db1 in az1)"
  value       = local.db1_ip_raw
}

