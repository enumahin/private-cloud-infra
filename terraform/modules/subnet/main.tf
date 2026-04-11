locals {
  k8s_master_ip_raw  = split("/", var.k8s_master_ip)[0]
  k8s_worker1_ip_raw = split("/", var.k8s_worker1_ip)[0]
  k8s_worker2_ip_raw = split("/", var.k8s_worker2_ip)[0]
  ci_cd_ip_raw       = split("/", var.ci_cd_ip)[0]
  obs_ip_raw         = split("/", var.obs_ip)[0]
  localstack_ip_raw  = split("/", var.localstack_ip)[0]
  db1_ip_raw         = split("/", var.db1_ip)[0]
  db2_ip_raw         = split("/", var.db2_ip)[0]
  db3_ip_raw         = split("/", var.db3_ip)[0]
}

