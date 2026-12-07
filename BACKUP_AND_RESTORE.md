# Backup & restore guide (Proxmox Backup Server)

Hypervisor-level backups of every VM/LXC **plus** the Proxmox host's own files, kept on a USB drive attached to the Proxmox host. **Users / on-call:** §2–§4 (check status, restore a guest or a file). **Operators:** §5–§7 (how it is built, rebuilding it, caveats).

**Related docs**

- [OBSERVABILITY.md](OBSERVABILITY.md) — monitoring stack (its VM is backed up like any guest).
- [ansible/README.md](ansible/README.md) — **`10-backups.yml`** (older per-service cron backups) is separate from this.
- PostgreSQL point-in-time recovery stays with **pgBackRest** on db1–db3 (repo `/srv/pgbackrest` on the host); this guide backs that repository up, it does not replace it.

> **Not in Ansible yet.** PBS was installed and configured by hand on 2026-12-07; §6 records every step so it can be rebuilt or codified as a role.

---

## 1. What is protected

| Data | How | Schedule (host time) | Kept |
|------|-----|----------------------|------|
| **All VMs and LXCs** (k8s nodes, ci-cd, observability, dhis2, db1–db3, db-lb, nexus-server, ci-db, templates) | PVE backup job **`nightly-pbs-usb`** → storage **`pbs-usb`**, mode **snapshot** (no guest downtime) | **01:00** daily | prune job (below) |
| **pgBackRest repository** `/srv/pgbackrest` (all Postgres backups + WAL) | **`pbs-host-backup.timer`** → archive `pgbackrest.pxar` | **03:30** daily (after pgBackRest's 02:30 run) | prune job |
| **NFS share** `/srv/nfs/k8s` (nfs-client PVs, Vault raft snapshots) | same, `nfs-k8s.pxar` | 03:30 | prune job |
| **Host config** `/etc`, `/etc/pve`, cluster DB `config.db`, root crontab | same, `etc.pxar`, `etc-pve.pxar`, `stage.pxar` | 03:30 | prune job |
| **`/root`** (Terraform state `/root/terraform`, cloudflared credentials, Ansible copy) | same, `root.pxar` (excludes `/root/images`, `.cache`, `terraform-backup-*`, `.terraform`) | 03:30 | prune job |

**Retention** — PBS prune job **`nightly-prune`** (04:30): **7 daily, 4 weekly, 3 monthly** per backup group. **Garbage collection** Sat 05:00 frees pruned chunks. **Verify job** `weekly-verify` Sun 05:00 re-reads chunks not verified in 30 days.

Backups are **incremental and deduplicated**: after the first full run only changed chunks are written.

**Not covered:** data held only in RAM; the USB drive itself (single copy — see §7).

---

## 2. Checking backups

| Where | How |
|-------|-----|
| PBS web UI | **`https://192.168.1.108:8007`** — log in as `root@pam` (Proxmox root password). *Datastore → usb-backup* shows snapshots, verify state, usage. |
| Proxmox UI | *Datacenter → Backup* (job `nightly-pbs-usb`); *Storage → pbs-usb → Backups* lists guest backups. |
| CLI (Proxmox host) | see below |

```bash
pvesm status | grep pbs-usb                       # free space as seen by PVE
pvesm list pbs-usb                                # guest backups
proxmox-backup-manager task list --limit 20       # recent prune/GC/verify tasks
journalctl -u pbs-host-backup.service -n 50       # last host-file backup
systemctl list-timers pbs-host-backup.timer
df -h /mnt/datastore/usb-backup
```

First runs (2026-12-07): host files 106 GB in 28 min (81 GB stored); test backups of ci-db and dhis2 restored successfully.

---

## 3. Restoring a guest (VM or LXC)

Prefer restoring to a **new VMID** first, check it, then swap. A restored guest keeps its **static IP** — **do not start it** while the original is running.

**UI:** *Storage → pbs-usb → Backups* → pick the snapshot → **Restore** → choose a new VMID, storage `local-lvm`, tick **Unique** (new MAC) → leave *Start after restore* **off**.

**CLI (Proxmox host):**

```bash
pvesm list pbs-usb | grep '/vm/111/'                      # find the snapshot volid
qmrestore pbs-usb:backup/vm/111/2026-12-07T21:53:11Z 911 --storage local-lvm --unique 1
pct restore 912 pbs-usb:backup/ct/112/2026-12-07T21:53:33Z --storage local-lvm --unique 1 --start 0
```

To **replace** a broken guest in place: stop and remove the original (`qm stop <id>`; `qm destroy <id>`), then restore the backup **with the original VMID** (omit `--unique` to keep the MAC). Afterwards `terraform plan` on the host should still show no changes (same VMID/name/size).

Single files from a VM disk: PBS UI → snapshot → **File Restore** (browse the disk image), or `proxmox-backup-client` *map* the image.

**Kubernetes nodes:** restoring a node VM brings back kubelet/etcd state as of the backup time. For the control plane prefer an etcd snapshot restore; for workers, re-joining a fresh VM (`02-k8s.yml --limit <worker>`) is usually cleaner. Stateful pods on `local-path` volumes (Vault, MinIO, zhenus on **k8s-worker1**) live inside that worker's disk.

---

## 4. Restoring host files

All commands on the Proxmox host as root. Set the client environment first (same values the backup script uses):

```bash
export PBS_REPOSITORY='pve@pbs!host@127.0.0.1:usb-backup'
export PBS_PASSWORD="$(cat /root/.pbs-token-host)"
export PBS_FINGERPRINT="$(proxmox-backup-manager cert info | awk '/Fingerprint/{print $NF}')"

proxmox-backup-client snapshot list                         # host/server/<time>
proxmox-backup-client catalog dump host/server/<time> | less
```

| Need | Command |
|------|---------|
| Browse an archive | `mkdir -p /mnt/restore && proxmox-backup-client mount host/server/<time> etc.pxar /mnt/restore` (unmount: `umount /mnt/restore`) |
| Restore a whole archive elsewhere | `proxmox-backup-client restore host/server/<time> root.pxar /root/restore-root` |
| One file/dir | `proxmox-backup-client restore host/server/<time> etc.pxar /tmp/etc --pattern 'cloudflared/**'` |
| Terraform state | restore `root.pxar` and copy `terraform/terraform.tfstate*` back to `/root/terraform/` |
| pgBackRest repository | stop backups/archiving first (Patroni maintenance), restore `pgbackrest.pxar` into `/srv/pgbackrest`, then use `pgbackrest --stanza=patroni info` / `restore` as usual |
| Proxmox cluster config | `stage.pxar` holds `pve-cluster-config.db` (SQLite copy of `/var/lib/pve-cluster/config.db`). Only restore with `pve-cluster` **stopped** and after reading the Proxmox docs on recovering `pmxcfs` — prefer copying individual guest configs from `etc-pve.pxar` (`qemu-server/<id>.conf`, `lxc/<id>.conf`). |

The **`pve@pbs!host`** token has **DatastoreBackup** only: it can create and read its own backups but cannot delete or prune.

---

## 5. Components (reference)

| Item | Value |
|------|-------|
| PBS version | `proxmox-backup-server` 4.2 on the Proxmox host itself (installed alongside PVE 9.3) |
| Datastore | **`usb-backup`** at **`/mnt/datastore/usb-backup`** (ext4) — systemd unit `mnt-datastore-usb\x2dbackup.mount` |
| Drive | 1 TB WD Blue USB HDD, serial **WD-WXW1E1593XXN** (`/dev/disk/by-id/ata-WDC_WD10JPVX-22JC3T0_WD-WXW1E1593XXN`) |
| PVE storage | **`pbs-usb`** (server 127.0.0.1, token `pve@pbs!pve`, `prune-backups keep-all=1` — pruning is done by PBS) |
| PBS user / tokens | `pve@pbs`; tokens **`pve@pbs!pve`** (guest backups) and **`pve@pbs!host`** (host files); ACL **DatastoreBackup** on `/datastore/usb-backup` for the user **and** both tokens (a token's rights are capped by its user's) |
| Token secrets | `/root/.pbs-token-pve`, `/root/.pbs-token-host` (mode 0600, never in git) |
| PVE job | `nightly-pbs-usb` — 01:00, all guests, snapshot mode, notes `{{guestname}}` |
| PBS jobs | `nightly-prune` 04:30 (7d/4w/3m) · GC `sat 05:00` · `weekly-verify` `sun 05:00` (`ignore-verified`, `outdated-after 30`) |
| Host-file backup | `/usr/local/sbin/pbs-host-backup.sh` + `pbs-host-backup.service` / `.timer` (03:30, `Persistent=true`, idle I/O) |
| Repos | `pbs-no-subscription.sources` enabled; **`pbs-enterprise.sources.disabled`** (the PBS package adds it; it returns 401 without a subscription and breaks `apt update`) |

---

## 6. Rebuilding the setup (operators)

Use when the host is reinstalled or the drive is replaced. Run as root on the Proxmox host.

**1. Repository + package** (keeps PVE consistent: Proxmox advises a full upgrade, not a partial one):

```bash
cat > /etc/apt/sources.list.d/pbs-no-subscription.sources <<'SRC'
Types: deb
URIs: http://download.proxmox.com/debian/pbs
Suites: trixie
Components: pbs-no-subscription
Signed-By: /usr/share/keyrings/proxmox-archive-keyring.gpg
SRC
apt-get update && apt-get full-upgrade -y && apt-get install -y proxmox-backup-server
[ -f /etc/apt/sources.list.d/pbs-enterprise.sources ] && \
  mv /etc/apt/sources.list.d/pbs-enterprise.sources /etc/apt/sources.list.d/pbs-enterprise.sources.disabled
```

**2. Prepare the drive** — ⚠ **erases it**. Identify it by **serial**, never by `/dev/sdX` alone, and check it holds nothing you need:

```bash
lsblk -o NAME,SIZE,TRAN,FSTYPE,LABEL,MODEL,SERIAL
pvs; vgs          # a drive from another Proxmox install shows a second VG named "pve" — see §7
wipefs -a /dev/sdX?* ; sgdisk --zap-all /dev/sdX ; wipefs -a /dev/sdX
proxmox-backup-manager disk fs create usb-backup --disk sdX --filesystem ext4 --add-datastore true
```

**3. User, tokens, ACLs, PVE storage:**

```bash
umask 077
proxmox-backup-manager user create pve@pbs --comment "Proxmox VE + host file backups"
for t in pve host; do
  proxmox-backup-manager user generate-token pve@pbs $t \
    | sed 's/^Result: //' | python3 -c 'import json,sys;print(json.load(sys.stdin)["value"])' > /root/.pbs-token-$t
  proxmox-backup-manager acl update /datastore/usb-backup DatastoreBackup --auth-id "pve@pbs!$t"
done
proxmox-backup-manager acl update /datastore/usb-backup DatastoreBackup --auth-id pve@pbs
FP=$(proxmox-backup-manager cert info | awk '/Fingerprint/{print $NF}')
pvesm add pbs pbs-usb --server 127.0.0.1 --datastore usb-backup --username 'pve@pbs!pve' \
  --password "$(cat /root/.pbs-token-pve)" --fingerprint "$FP" --content backup --prune-backups keep-all=1
```

**4. Jobs:**

```bash
proxmox-backup-manager prune-job create nightly-prune --store usb-backup --schedule "04:30" \
  --keep-daily 7 --keep-weekly 4 --keep-monthly 3
proxmox-backup-manager datastore update usb-backup --gc-schedule "sat 05:00"
proxmox-backup-manager verify-job create weekly-verify --store usb-backup --schedule "sun 05:00" \
  --ignore-verified true --outdated-after 30
pvesh create /cluster/backup --id nightly-pbs-usb --schedule "01:00" --storage pbs-usb --all 1 \
  --mode snapshot --enabled 1 --notes-template "{{guestname}}"
```

**5. Host-file backup** — install these three files, `chmod 700` the script, `apt-get install -y sqlite3`, then `systemctl daemon-reload && systemctl enable --now pbs-host-backup.timer`.

`/usr/local/sbin/pbs-host-backup.sh`:

```bash
#!/bin/bash
# Back up Proxmox host files (not covered by guest backups) to PBS datastore usb-backup.
# Runs from pbs-host-backup.timer (03:30, after pgBackRest's 02:30 run).
# Retention is handled by the PBS prune job "nightly-prune".
set -euo pipefail
export PBS_REPOSITORY="pve@pbs!host@127.0.0.1:usb-backup"
PBS_PASSWORD="$(cat /root/.pbs-token-host)"; export PBS_PASSWORD
PBS_FINGERPRINT="$(proxmox-backup-manager cert info | awk '/Fingerprint/{print $NF}')"; export PBS_FINGERPRINT

# Consistent copy of the cluster config DB (/etc/pve is only a FUSE view of it) + root crontab.
STAGE=/var/tmp/pbs-host-stage
rm -rf "$STAGE"; mkdir -p "$STAGE"
sqlite3 /var/lib/pve-cluster/config.db ".backup $STAGE/pve-cluster-config.db"
crontab -l > "$STAGE/root.crontab" 2>/dev/null || true

proxmox-backup-client backup \
  pgbackrest.pxar:/srv/pgbackrest \
  nfs-k8s.pxar:/srv/nfs/k8s \
  etc.pxar:/etc \
  etc-pve.pxar:/etc/pve \
  root.pxar:/root \
  stage.pxar:"$STAGE" \
  --backup-type host --backup-id "$(hostname)" \
  --exclude /images --exclude /.cache --exclude '/terraform-backup-*' \
  --exclude /terraform/.terraform

rm -rf "$STAGE"
```

`/etc/systemd/system/pbs-host-backup.service`:

```ini
[Unit]
Description=Back up Proxmox host files to PBS (usb-backup)
After=proxmox-backup-proxy.service mnt-datastore-usb\x2dbackup.mount
Requires=mnt-datastore-usb\x2dbackup.mount

[Service]
Type=oneshot
Nice=10
IOSchedulingClass=idle
ExecStart=/usr/local/sbin/pbs-host-backup.sh
```

`/etc/systemd/system/pbs-host-backup.timer`:

```ini
[Unit]
Description=Nightly Proxmox host file backup to PBS

[Timer]
OnCalendar=*-*-* 03:30:00
Persistent=true
RandomizedDelaySec=5min

[Install]
WantedBy=timers.target
```

**6. Test:** `vzdump <small-ctid> --storage pbs-usb --mode snapshot`, restore it to a spare VMID with `--start 0` (§3), inspect, `pct destroy`/`qm destroy` the copy; `systemctl start pbs-host-backup.service` and watch `journalctl -fu pbs-host-backup`.

---

## 7. Caveats and risks

- **Single copy, same machine.** The drive protects against disk failure and mistakes, **not** against losing the host (theft, fire, surge). Rotate a second drive off-site, or add a PBS **sync job** / remote.
- **Not encrypted.** Backups contain secrets (`/root/.cloudflared`, Terraform state, tfvars, guest disks). Keep the drive physically secure; consider client-side encryption (key management required — losing the key loses the backups).
- **Never boot the host with another Proxmox system disk attached.** Its LVM volume group is also named **`pve`**; with two `pve` VGs the host can activate the wrong root at boot. Wipe or detach such drives first (§6 step 2).
- **USB detach:** if the drive is unplugged, jobs fail (the mount unit is required) — they do not write to the root disk. Re-plug and `systemctl start 'mnt-datastore-usb\x2dbackup.mount'`.
- **Size:** first full run ≈ 81 GB host files + guests; with 7/4/3 retention and dedup, ~1 TB is the comfortable minimum. Watch `pvesm status`.
- **Crash-consistent guests.** No QEMU guest agent in the VMs, so disks are captured as after a power cut; databases rely on pgBackRest for consistent recovery.
