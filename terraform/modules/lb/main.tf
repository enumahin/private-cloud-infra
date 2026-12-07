# HAProxy LXC (Ansible `loadbalancer` role). Starts with Postgres backends; add more listeners in Ansible later.
resource "proxmox_lxc" "lb" {
  target_node  = var.target_node
  hostname     = "db-lb"
  ostemplate   = var.ubuntu_template
  cores        = var.lb_cores
  memory       = var.lb_ram
  swap         = 256
  password     = var.lxc_password
  unprivileged = false
  # Ubuntu 24.04: without nesting, eth0 stays DOWN and never gets the static IP.
  start  = true
  onboot = true

  features {
    nesting = true
  }

  rootfs {
    storage = "local-lvm"
    size    = var.lb_disk
  }

  network {
    name   = "eth0"
    bridge = var.az_nets[var.lb_az].bridge
    ip     = var.lb_ip
    gw     = var.az_nets[var.lb_az].gateway
  }

  timeouts {
    create = var.lxc_create_timeout
  }

  # Create-only / already-live settings (nesting=1 set on CT 104); avoid pushing config to the running CT.
  lifecycle {
    ignore_changes = [ostemplate, password, start, features]
  }
}
