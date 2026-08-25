resource "proxmox_vm_qemu" "k8s_master" {
  target_node = var.target_node
  name        = "k8s-master"
  cpu {
    cores       = var.k8s_master_cores
  }
  memory      = var.k8s_master_ram
  clone       = var.vm_template
  full_clone  = true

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
}

resource "proxmox_vm_qemu" "k8s_worker1" {
  count = var.k8s_worker_count >= 1 ? 1 : 0

  target_node = var.target_node
  name        = "k8s-worker1"
  cpu {
    cores       = var.k8s_worker_cores
  }
  memory      = var.k8s_worker_ram
  clone       = var.vm_template
  full_clone  = true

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

  depends_on = [proxmox_vm_qemu.k8s_master]
}

resource "proxmox_vm_qemu" "k8s_worker2" {
  count = var.k8s_worker_count >= 2 ? 1 : 0

  target_node = var.target_node
  name        = "k8s-worker2"
  cpu {
    cores       = var.k8s_worker_cores
  }
  memory      = var.k8s_worker_ram
  clone       = var.vm_template
  full_clone  = true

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
    bridge    = var.az_nets["az2"].bridge
    model     = "virtio"
    firewall  = false
    link_down = false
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
    cores       = var.ci_cd_cores
  }
  memory      = var.ci_cd_ram
  clone       = var.vm_template
  full_clone  = true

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
    cores       = var.obs_cores
  }
  memory      = var.obs_ram
  clone       = var.vm_template
  full_clone  = true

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
    id        = 0
    bridge    = var.az_nets["az2"].bridge
    model     = "virtio"
    firewall  = false
    link_down = false
  }

  depends_on = [proxmox_vm_qemu.ci_cd]
}

resource "proxmox_vm_qemu" "localstack" {
  target_node = var.target_node
  name        = "localstack"
  cpu {
    cores       = var.localstack_cores
  }
  memory      = var.localstack_ram
  clone       = var.vm_template
  full_clone  = true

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

  depends_on = [proxmox_vm_qemu.ci_cd]
}
