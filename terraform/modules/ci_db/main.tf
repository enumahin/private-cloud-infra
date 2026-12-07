# ci-db: small unprivileged LXC (Postgres for the CI tier). No host mounts by design.
resource "proxmox_lxc" "ci_db" {
  target_node     = var.target_node
  hostname        = "ci-db"
  ostemplate      = var.ubuntu_template
  cores           = var.cores
  memory          = var.ram
  swap            = var.swap
  password        = var.lxc_password
  ssh_public_keys = var.ssh_public_keys
  unprivileged    = true
  start           = true
  onboot          = true

  # Ubuntu 24.04: without nesting, eth0 stays DOWN and never gets the static IP.
  features {
    nesting = true
  }

  rootfs {
    storage = "local-lvm"
    size    = var.disk
  }

  network {
    name   = "eth0"
    bridge = var.az_nets[var.az].bridge
    ip     = var.ip
    gw     = var.az_nets[var.az].gateway
  }

  timeouts {
    create = var.lxc_create_timeout
  }

  lifecycle {
    ignore_changes = [ostemplate, password, ssh_public_keys, start]
  }
}
