resource "proxmox_vm_qemu" "k8s_master" {
  target_node = var.target_node
  name        = "k8s-master"
  cpu {
    cores = var.k8s_master_cores
  }
  memory     = var.k8s_master_ram
  clone      = var.vm_template
  full_clone = true
  onboot     = true

  disks {
    ide {
      ide3 {
        cloudinit {
          storage = var.vm_storage
        }
      }
    }
    scsi {
      scsi0 {
        disk {
          size    = var.k8s_master_disk
          storage = var.vm_storage
        }
      }
    }
  }

  network {
    id        = 0
    bridge    = var.az_nets["az1"].bridge
    model     = "virtio"
    firewall  = false
    link_down = false
  }

  # Serial console (added on the host for `qm terminal`).
  serial {
    id   = 1
    type = "socket"
  }

  # tags is " " on the live VMs; avoid a perpetual diff.
  lifecycle {
    ignore_changes = [tags]
  }
}

resource "proxmox_vm_qemu" "k8s_worker1" {
  count = var.k8s_worker_count >= 1 ? 1 : 0

  target_node = var.target_node
  name        = "k8s-worker1"
  cpu {
    cores = var.k8s_worker_cores
  }
  memory     = var.k8s_worker_ram
  clone      = var.vm_template
  full_clone = true
  onboot     = true

  disks {
    ide {
      ide3 {
        cloudinit {
          storage = var.vm_storage
        }
      }
    }
    scsi {
      scsi0 {
        disk {
          size    = var.k8s_worker_disk
          storage = var.vm_storage
        }
      }
    }
  }

  network {
    id        = 0
    bridge    = var.az_nets["az1"].bridge
    model     = "virtio"
    firewall  = false
    link_down = false
  }

  # Serial console (added on the host for `qm terminal`).
  serial {
    id   = 0
    type = "socket"
  }

  # tags is " " on the live VMs; avoid a perpetual diff.
  lifecycle {
    ignore_changes = [tags]
  }

  depends_on = [proxmox_vm_qemu.k8s_master]
}

resource "proxmox_vm_qemu" "k8s_worker2" {
  count = var.k8s_worker_count >= 2 ? 1 : 0

  target_node = var.target_node
  name        = "k8s-worker2"
  cpu {
    cores = var.k8s_worker2_cores
    type  = "host"
  }
  memory     = var.k8s_worker2_ram
  balloon    = 0
  clone      = var.cloudinit_template
  full_clone = true
  onboot     = true
  agent      = 0
  scsihw     = "virtio-scsi-single"
  boot       = "order=scsi0"
  os_type    = "cloud-init"

  # Cloud-init: static IP + devops user (template ubuntu-2404-32g is a stock Ubuntu 24.04 cloud image).
  ciuser       = var.cloudinit_user
  sshkeys      = var.cloudinit_ssh_keys
  ipconfig0    = "ip=${var.k8s_worker2_ip},gw=${var.az_nets["az2"].gateway}"
  nameserver   = var.cloudinit_nameserver
  searchdomain = var.cloudinit_searchdomain

  disks {
    ide {
      ide3 {
        cloudinit {
          storage = var.vm_storage
        }
      }
    }
    scsi {
      scsi0 {
        disk {
          size     = var.k8s_worker2_disk
          storage  = var.vm_storage
          iothread = true
        }
      }
    }
  }

  network {
    id        = 0
    bridge    = var.az_nets["az2"].bridge
    model     = "virtio"
    firewall  = false
    link_down = false
  }

  serial {
    id   = 0
    type = "socket"
  }

  lifecycle {
    ignore_changes = [tags]
    precondition {
      condition     = length(trimspace(var.cloudinit_ssh_keys)) > 0
      error_message = "cloudinit_ssh_keys must be set (tfvars) before creating cloud-init VMs."
    }
  }

  depends_on = [
    proxmox_vm_qemu.k8s_master,
    proxmox_vm_qemu.k8s_worker1,
  ]
}

resource "proxmox_vm_qemu" "ci_cd" {
  target_node = var.target_node
  name        = "ci-cd"
  cpu {
    cores = var.ci_cd_cores
  }
  memory     = var.ci_cd_ram
  clone      = var.vm_template
  full_clone = true
  onboot     = true

  disks {
    ide {
      ide3 {
        cloudinit {
          storage = var.vm_storage
        }
      }
    }
    scsi {
      scsi0 {
        disk {
          size    = var.ci_cd_disk
          storage = var.vm_storage
        }
      }
    }
  }

  network {
    id        = 0
    bridge    = var.az_nets["az1"].bridge
    model     = "virtio"
    firewall  = false
    link_down = false
  }

  # Serial console (added on the host for `qm terminal`).
  serial {
    id   = 0
    type = "socket"
  }

  # tags is " " on the live VMs; avoid a perpetual diff.
  lifecycle {
    ignore_changes = [tags]
  }

  depends_on = [
    proxmox_vm_qemu.k8s_master,
    proxmox_vm_qemu.k8s_worker1,
    proxmox_vm_qemu.k8s_worker2,
  ]
}

resource "proxmox_vm_qemu" "observability" {
  count = var.create_observability_vm ? 1 : 0

  target_node = var.target_node
  name        = "observability"
  cpu {
    cores = var.obs_cores
    type  = "host"
  }
  memory     = var.obs_ram
  balloon    = 0
  clone      = var.cloudinit_template
  full_clone = true
  onboot     = true
  agent      = 0
  scsihw     = "virtio-scsi-single"
  boot       = "order=scsi0"
  os_type    = "cloud-init"

  # Cloud-init: static IP + devops user (template ubuntu-2404-32g is a stock Ubuntu 24.04 cloud image).
  ciuser       = var.cloudinit_user
  sshkeys      = var.cloudinit_ssh_keys
  ipconfig0    = "ip=${var.obs_ip},gw=${var.az_nets["az2"].gateway}"
  nameserver   = var.cloudinit_nameserver
  searchdomain = var.cloudinit_searchdomain

  disks {
    ide {
      ide3 {
        cloudinit {
          storage = var.vm_storage
        }
      }
    }
    scsi {
      scsi0 {
        disk {
          size     = var.obs_disk
          storage  = var.vm_storage
          iothread = true
        }
      }
    }
  }

  network {
    id        = 0
    bridge    = var.az_nets["az2"].bridge
    model     = "virtio"
    firewall  = false
    link_down = false
  }

  serial {
    id   = 0
    type = "socket"
  }

  lifecycle {
    ignore_changes = [tags]
    precondition {
      condition     = length(trimspace(var.cloudinit_ssh_keys)) > 0
      error_message = "cloudinit_ssh_keys must be set (tfvars) before creating cloud-init VMs."
    }
  }

  depends_on = [
    proxmox_vm_qemu.ci_cd,
  ]
}

resource "proxmox_vm_qemu" "localstack" {
  count = var.create_localstack_vm ? 1 : 0

  target_node = var.target_node
  name        = "localstack"
  cpu {
    cores = var.localstack_cores
  }
  memory     = var.localstack_ram
  clone      = var.vm_template
  full_clone = true
  onboot     = true

  disks {
    ide {
      ide3 {
        cloudinit {
          storage = var.vm_storage
        }
      }
    }
    scsi {
      scsi0 {
        disk {
          size    = var.localstack_disk
          storage = var.vm_storage
        }
      }
    }
  }

  network {
    id        = 0
    bridge    = var.az_nets["az1"].bridge
    model     = "virtio"
    firewall  = false
    link_down = false
  }

  # Serial console (added on the host for `qm terminal`).
  serial {
    id   = 0
    type = "socket"
  }

  # tags is " " on the live VMs; avoid a perpetual diff.
  lifecycle {
    ignore_changes = [tags]
  }

  depends_on = [proxmox_vm_qemu.ci_cd]
}

resource "proxmox_vm_qemu" "dhis2" {
  count = var.create_dhis2_vm ? 1 : 0

  target_node = var.target_node
  name        = "dhis2"
  cpu {
    cores = var.dhis2_cores
    type  = "host"
  }
  memory     = var.dhis2_ram
  balloon    = 0
  clone      = var.cloudinit_template
  full_clone = true
  onboot     = true
  agent      = 0
  scsihw     = "virtio-scsi-single"
  boot       = "order=scsi0"
  os_type    = "cloud-init"

  # Cloud-init: static IP + devops user (template ubuntu-2404-32g is a stock Ubuntu 24.04 cloud image).
  ciuser       = var.cloudinit_user
  sshkeys      = var.cloudinit_ssh_keys
  ipconfig0    = "ip=${var.dhis2_ip},gw=${var.az_nets["az1"].gateway}"
  nameserver   = var.cloudinit_nameserver
  searchdomain = var.cloudinit_searchdomain

  disks {
    ide {
      ide3 {
        cloudinit {
          storage = var.vm_storage
        }
      }
    }
    scsi {
      scsi0 {
        disk {
          size     = var.dhis2_disk
          storage  = var.vm_storage
          iothread = true
        }
      }
    }
  }

  network {
    id        = 0
    bridge    = var.az_nets["az1"].bridge
    model     = "virtio"
    firewall  = false
    link_down = false
  }

  serial {
    id   = 0
    type = "socket"
  }

  lifecycle {
    ignore_changes = [tags]
    precondition {
      condition     = length(trimspace(var.cloudinit_ssh_keys)) > 0
      error_message = "cloudinit_ssh_keys must be set (tfvars) before creating cloud-init VMs."
    }
  }

  depends_on = [
    proxmox_vm_qemu.ci_cd,
  ]
}
