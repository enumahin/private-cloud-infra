# Run Terraform on the Proxmox host (workaround for "no route to host" on Mac)

If Terraform from your Mac fails with `dial tcp 192.168.0.108:8006: connect: no route to host` while SSH/curl work, run Terraform **on the Proxmox host** and use the API at localhost.

## One-time setup on the Proxmox host

**1. From your Mac: copy terraform to the host**

```bash
cd /path/to/proxmox-private-cloud
scp -r terraform root@192.168.0.108:/root/
```

**2. SSH into Proxmox**

```bash
ssh root@192.168.0.108
```

**3. On the Proxmox host: install Terraform**

```bash
apt update && apt install -y curl unzip
curl -fsSL "https://releases.hashicorp.com/terraform/1.6.6/terraform_1.6.6_linux_amd64.zip" -o /tmp/tf.zip
unzip -o /tmp/tf.zip -d /usr/local/bin
terraform -version
```

**4. On the Proxmox host: point API to localhost**

Edit `/root/terraform/terraform.tfvars` and set:

```hcl
pm_api_url = "https://127.0.0.1:8006/api2/json"
```

Keep your existing token/password and other variables. Set `target_node` to your real node name (e.g. `"server"` — check with `ls /etc/pve/nodes/`).

## Run Terraform (on the Proxmox host)

```bash
cd /root/terraform
terraform init
terraform plan
terraform apply
```

State is stored under `/root/terraform/`. To run Terraform again after editing on your Mac, copy the dir again: `scp -r terraform root@192.168.0.108:/root/` then SSH and run `terraform plan` / `apply` from `/root/terraform`.

**VMs and LXCs (provider 3.x):** Default create is **4 QEMU VMs** (k8s-master, k8s-worker1, ci-cd, localstack) and **4 LXCs** (db1–db3 + **db-lb**) by full clone from `vm_template` on **vmbr0 / 192.168.1.0/24** (`use_az_bridges = false`). Optional: `k8s_worker_count = 2` for worker2; `create_observability_vm = true` for a dedicated obs VM. Separate AZ bridges: create vmbr10/11/12 and set `use_az_bridges = true`.

**If you see "vm '113' not found" (or similar) for `proxmox_lxc.db2` / `proxmox_lxc.db3`:** The state references LXCs that no longer exist on Proxmox. Remove them from state so Terraform will create new ones: `terraform state rm 'proxmox_lxc.db2'` and `terraform state rm 'proxmox_lxc.db3'`, then run `terraform plan` and `terraform apply` again.

**Creation order:** Resources are created in sequence to avoid provider hangs: db1 → db2 → db3 (LXCs), then k8s_master → k8s_worker1 (if `k8s_worker_count >= 1`) → k8s_worker2 (if `k8s_worker_count >= 2`) → ci_cd → localstack (and observability only if `create_observability_vm`). Only one LXC and one QEMU create run at a time.

**Create timeouts:** Each VM and LXC has a `timeouts { create = ... }` (default 10m for VMs, 5m for LXCs). If the provider hangs, Terraform will **fail with a timeout error** instead of waiting forever. Check Proxmox UI to see what was actually created, then fix state or retry. To fail faster while debugging, set in `terraform.tfvars`: `vm_create_timeout = "3m"` and `lxc_create_timeout = "2m"`.

**If apply times out or hangs on "Still creating...":**
1. **Cancel** with `Ctrl+C` if it didn’t already time out.
2. **Check Proxmox UI:** Datacenter → server → see which VMs/containers exist. If they exist but Terraform timed out, run `terraform apply` again; Terraform may then try to create only what’s missing (or you may need to import or fix state). If nothing new appears, the create API may never be sent (known with clone; can happen with ISO too).
3. **Minimal apply:** Comment out all resources in `main.tf` except `proxmox_lxc.db1` and `proxmox_vm_qemu.k8s_master`, run `terraform apply`. If db1 and k8s_master complete, uncomment the next resources and apply again. If even one LXC or one VM hangs, the issue is provider/Proxmox for that resource type.
4. **Provider upgrade:** Try `version = "~> 2.9"` in `versions.tf`, run `terraform init -upgrade`, then apply again.

**Debug log (terraform-provider-proxmox.log):**
- **LXC:** Look for `POST /nodes/server/lxc` and task `exitstatus":"OK"`. If you see that but Terraform still says "Still creating...", the provider may be stuck after the task (e.g. config/HA read).
- **QEMU:** Look for `POST /nodes/server/qemu` (ISO create) or `POST .../qemu/100/clone` (clone). If there is only `[QemuVmCreate] checking for duplicate name` and `GET .../cluster/nextid` and no POST, the provider never sent the create (known clone bug; serial creation via `depends_on` + `pm_parallel = 1` should reduce this).
