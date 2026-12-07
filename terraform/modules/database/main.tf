# --- Database LXCs: db1=AZ1, db2=AZ2, db3=AZ3 ---
# Live CTs also carry mp0: <pgbackrest_host_path> -> <pgbackrest_mount_path> (bind mount).
# Recreate it by hand after a rebuild:
#   pct set <vmid> -mp0 /srv/pgbackrest,mp=/var/lib/pgbackrest
resource "proxmox_lxc" "db1" {
  target_node  = var.target_node
  hostname     = "db1"
  ostemplate   = var.ubuntu_template
  cores        = var.db_cores
  memory       = var.db_ram
  swap         = 512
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
    size    = var.db_disks["db1"]
  }

  network {
    name   = "eth0"
    bridge = var.az_nets["az1"].bridge
    ip     = var.db1_ip
    gw     = var.az_nets["az1"].gateway
  }

  timeouts {
    create = var.lxc_create_timeout
  }

  # mp0 is a host bind mount (pgBackRest repo) added outside Terraform; the
  # provider cannot manage bind mounts cleanly, so never let it touch them.
  # ostemplate/password/start are create-only; features (nesting=1) is already set on the
  # live CTs but absent from state — an update would push config to running containers.
  lifecycle {
    ignore_changes = [mountpoint, ostemplate, password, start, features]
  }
}

resource "proxmox_lxc" "db2" {
  target_node  = var.target_node
  hostname     = "db2"
  ostemplate   = var.ubuntu_template
  cores        = var.db_cores
  memory       = var.db_ram
  swap         = 512
  password     = var.lxc_password
  unprivileged = false
  start        = true
  onboot       = true

  features {
    nesting = true
  }

  rootfs {
    storage = "local-lvm"
    size    = var.db_disks["db2"]
  }

  network {
    name   = "eth0"
    bridge = var.az_nets["az2"].bridge
    ip     = var.db2_ip
    gw     = var.az_nets["az2"].gateway
  }

  depends_on = [proxmox_lxc.db1]

  timeouts {
    create = var.lxc_create_timeout
  }

  # mp0 is a host bind mount (pgBackRest repo) added outside Terraform; the
  # provider cannot manage bind mounts cleanly, so never let it touch them.
  # ostemplate/password/start are create-only; features (nesting=1) is already set on the
  # live CTs but absent from state — an update would push config to running containers.
  lifecycle {
    ignore_changes = [mountpoint, ostemplate, password, start, features]
  }
}

resource "proxmox_lxc" "db3" {
  target_node  = var.target_node
  hostname     = "db3"
  ostemplate   = var.ubuntu_template
  cores        = var.db_cores
  memory       = var.db_ram
  swap         = 512
  password     = var.lxc_password
  unprivileged = false
  start        = true
  onboot       = true

  features {
    nesting = true
  }

  rootfs {
    storage = "local-lvm"
    size    = var.db_disks["db3"]
  }

  network {
    name   = "eth0"
    bridge = var.az_nets["az3"].bridge
    ip     = var.db3_ip
    gw     = var.az_nets["az3"].gateway
  }

  depends_on = [proxmox_lxc.db2]

  timeouts {
    create = var.lxc_create_timeout
  }

  # mp0 is a host bind mount (pgBackRest repo) added outside Terraform; the
  # provider cannot manage bind mounts cleanly, so never let it touch them.
  # ostemplate/password/start are create-only; features (nesting=1) is already set on the
  # live CTs but absent from state — an update would push config to running containers.
  lifecycle {
    ignore_changes = [mountpoint, ostemplate, password, start, features]
  }
}

