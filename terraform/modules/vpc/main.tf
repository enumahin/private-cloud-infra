locals {
  az1_net = {
    bridge  = (var.use_multi_az && var.use_az_bridges) ? var.az1_bridge : var.bridge
    gateway = (var.use_multi_az && var.use_az_bridges && !var.use_single_gateway) ? var.az1_gateway : var.gateway
  }

  az2_net = {
    bridge  = (var.use_multi_az && var.use_az_bridges) ? var.az2_bridge : var.bridge
    gateway = (var.use_multi_az && var.use_az_bridges && !var.use_single_gateway) ? var.az2_gateway : var.gateway
  }

  az3_net = {
    bridge  = (var.use_multi_az && var.use_az_bridges) ? var.az3_bridge : var.bridge
    gateway = (var.use_multi_az && var.use_az_bridges && !var.use_single_gateway) ? var.az3_gateway : var.gateway
  }
}

