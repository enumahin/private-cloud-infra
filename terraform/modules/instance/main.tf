resource "proxmox_vm_qemu" "k8s_master" {
  target_node  = var.target_node
  name         = "k8s-master"
  cores        = var.k8s_master_cores
  memory       = var.k8s_master_ram
  clone        = var.vm_template
  full_clone   = true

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
    bridge    = var.az_nets["az1"].bridge
    model     = "virtio"
    firewall  = false
    link_down = false
  }
}

resource "proxmox_vm_qemu" "k8s_worker1" {
  target_node  = var.target_node
  name         = "k8s-worker1"
  cores        = var.k8s_worker_cores
  memory       = var.k8s_worker_ram
  clone        = var.vm_template
  full_clone   = true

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
    bridge    = var.az_nets["az1"].bridge
    model     = "virtio"
    firewall  = false
    link_down = false
  }

  depends_on = [proxmox_vm_qemu.k8s_master]
}

resource "proxmox_vm_qemu" "k8s_worker2" {
  target_node  = var.target_node
  name         = "k8s-worker2"
  cores        = var.k8s_worker_cores
  memory       = var.k8s_worker_ram
  clone        = var.vm_template
  full_clone   = true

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
    bridge    = var.az_nets["az2"].bridge
    model     = "virtio"
    firewall  = false
    link_down = false
  }

  depends_on = [proxmox_vm_qemu.k8s_worker1]
}

resource "proxmox_vm_qemu" "ci_cd" {
  target_node  = var.target_node
  name         = "ci-cd"
  cores        = var.ci_cd_cores
  memory       = var.ci_cd_ram
  clone        = var.vm_template
  full_clone   = true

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
    bridge    = var.az_nets["az1"].bridge
    model     = "virtio"
    firewall  = false
    link_down = false
  }

  depends_on = [proxmox_vm_qemu.k8s_worker2]
}

resource "proxmox_vm_qemu" "observability" {
  target_node  = var.target_node
  name         = "observability"
  cores        = var.obs_cores
  memory       = var.obs_ram
  clone        = var.vm_template
  full_clone   = true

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
          size    = var.obs_disk
          storage = var.vm_storage
        }
      }
    }
  }

  network {
    bridge    = var.az_nets["az2"].bridge
    model     = "virtio"
    firewall  = false
    link_down = false
  }

  depends_on = [proxmox_vm_qemu.ci_cd]
}

resource "proxmox_vm_qemu" "localstack" {
  target_node  = var.target_node
  name         = "localstack"
  cores        = var.localstack_cores
  memory       = var.localstack_ram
  clone        = var.vm_template
  full_clone   = true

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
    bridge    = var.az_nets["az2"].bridge
    model     = "virtio"
    firewall  = false
    link_down = false
  }

  depends_on = [proxmox_vm_qemu.observability]
}

