output "az_nets" {
  description = "Effective per-AZ network settings used by the rest of the module set."
  value = {
    az1 = local.az1_net
    az2 = local.az2_net
    az3 = local.az3_net
  }
}

