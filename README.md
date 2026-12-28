# homelab

Infrastructure-as-code for my home lab: a [Talos Linux](https://www.talos.dev/) Kubernetes cluster running on Proxmox, and the self-hosted services that live on it.

Everything the cluster runs is declared in this repository. Secrets are committed only in encrypted form with [SOPS](https://github.com/getsops/sops).

## What runs here

**Platform**
- **Talos Linux**: immutable, API-managed Kubernetes OS running as VMs on Proxmox.
- **Flux** (via the Flux Operator): GitOps. The cluster reconciles itself from this repository.
- **Tailscale operator**: private access to services over the tailnet, with HTTPS and no ports open to the internet.
- **CloudNativePG**: PostgreSQL operator for app databases.
- **local-path-provisioner**: node-local storage, plus NFS for bulk media. Never mount a local-path volume with `subPath`: on Talos 1.14 such mounts land in the kubelet's container layer instead of the disk and are lost on reboot.

**Observability**
- **kube-prometheus-stack**: Prometheus, Grafana (GitHub sign-in) and Alertmanager.
- **Loki + Grafana Alloy**: every container's logs and Kubernetes events, searchable in Grafana for 7 days.
- Alerts go to **Telegram**; a **healthchecks.io** heartbeat reports when the whole homelab is down.
- **[Gatus](https://gatus.io/)**: uptime checks for every service, also alerting to Telegram.

**Apps**
- **[Immich](https://immich.app/)**: self-hosted photo and video library, replacing cloud photo storage.
- **[Home Assistant](https://www.home-assistant.io/)**: home automation, running as its own VM on Proxmox.
- **[AdGuard Home](https://adguard.com/adguard-home/overview.html)**: DNS-level ad and tracker blocking for every device on the tailnet.
- **[Copyparty](https://github.com/9001/copyparty)**: web file server for a shared folder on the USB drive; upload and download from any tailnet device's browser, no login.
- **[Vaultwarden](https://github.com/dani-garcia/vaultwarden)**: Bitwarden-compatible password manager, tailnet only.
- **[Homepage](https://gethomepage.dev/)**: start page linking everything, with live status.
- **[Claude Code](https://code.claude.com/docs/en/remote-control) agent**: an always-on Claude Code session in the cluster, steered from the Claude app. Read-only cluster access; proposed changes come back as diffs.

**Backups**
- Nightly **restic** backups to **Backblaze B2** (encrypted, versioned) of the Immich database dumps, Home Assistant's backups, Vaultwarden's data and AdGuard Home's settings. Home Assistant writes its backups to a share on `pve1`.
- **[Backrest](https://github.com/garethgeorge/backrest)**: web UI to browse the B2 snapshots and restore or download files. Browse/restore only; the nightly job does the backups and pruning.

**Planned**
- Off-site backup of the photo library itself.
- More self-hosted services over time.

## Layout

```
clusters/homelab/ Flux entry point: the FluxInstance and what to sync, in order
infrastructure/   cluster-wide components: storage, operators, networking, monitoring
apps/             self-hosted applications
proxmox/          Proxmox VMs (Home Assistant, Talos nodes), managed with OpenTofu
tailscale/        tailnet access policy and DNS settings, managed with OpenTofu
talos/            Talos cluster secrets (SOPS-encrypted)
```

## Development

- **Updates**: [Renovate](https://docs.renovatebot.com/) opens pull requests for new chart, image, provider and action versions; merging deploys them through Flux.
- **Checks**: [pre-commit](https://pre-commit.com/) runs linting, secret scanning (gitleaks) and [Conventional Commits](https://www.conventionalcommits.org/) message checks locally, and the same checks run in CI on every pull request. Enable them once per clone:

  ```bash
  pre-commit install --hook-type pre-commit --hook-type commit-msg
  ```
- **Releases**: [Release Drafter](https://github.com/release-drafter/release-drafter) drafts release notes from commit messages and PR titles: `feat` raises the minor version, `!` the major, anything else the patch. Publish the draft on GitHub when you want a release.

## Secrets

Secrets are encrypted with SOPS before they are committed; recipients are configured in `.sops.yaml`. No plaintext credential is ever stored in this repository.

## Restoring from backup

Nightly restic snapshots in B2 hold the Immich database dumps, Home Assistant's backups, Vaultwarden's data and AdGuard Home's settings (`/backup/immich-db`, `/backup/home-assistant`, `/backup/vaultwarden`, `/backup/adguard`). They do not hold the photos or Copyparty's shared folder. Restoring needs the restic password (`infrastructure/backups/b2.sops.yaml`) and the B2 key, so keep both outside the homelab too.

**Restore drill for Vaultwarden** (tested 2026-10-10): brings the latest snapshot up in a throwaway, RAM-only pod with its own tailnet address. Log in with your master password, check the entries, change nothing, then delete it.

```bash
kubectl apply  -f infrastructure/backups/restore-test/vaultwarden.yaml
# https://vault-restore-test.<tailnet>.ts.net
kubectl delete -f infrastructure/backups/restore-test/vaultwarden.yaml
```

The real restores, into the live apps, are step 5 of [Rebuilding from scratch](#5-app-data).

**Restore drill for Immich:** loads the newest database dump into a throwaway Postgres and starts Immich on it. Photos are read from the live library (mounted read-only), so this proves the database restores, not the photos.

```bash
kubectl apply -f infrastructure/backups/restore-test/immich.yaml
kubectl logs -n backups immich-restore-test -c fetch-dump -f    # which dump it took
kubectl logs -n backups immich-restore-test -c restore-db -f    # ends with RESTORE OK
kubectl port-forward -n backups pod/immich-restore-test 2283:2283
# http://localhost:2283: log in, open some photos and an album
kubectl delete -f infrastructure/backups/restore-test/immich.yaml
```

**Restore drill for Home Assistant:** restores the newest backup with Home Assistant's own restore code into a throwaway Home Assistant whose network is cut, so it cannot touch any device. It asks for the backup encryption key; keep that key outside the homelab too.

```bash
infrastructure/backups/restore-test/home-assistant.sh
# http://localhost:8124: log in, check dashboards and automations, then Ctrl+C
```

## Rebuilding from scratch

The platform comes back from Git, and the apps' data from B2 (step 5). The photos and Copyparty's shared folder have no backup: they survive only if the USB drive does.

These steps have been tested in parts, never end to end on a new host.

**Needs:** the age key (`~/.config/sops/age/keys.txt`, or the PGP recovery key), `sops`, `tofu`, `talosctl`, `kubectl`, `helm`, and the restic password and B2 key.

### 0. Tailnet

Every tailnet device uses AdGuard Home in the cluster for DNS, so while it is down they can't resolve anything. In the [Tailscale admin console](https://login.tailscale.com/admin):

1. **DNS:** replace the AdGuard nameserver with a public one (`1.1.1.1`) until step 5.
2. **Machines:** remove the dead ones: `pve1`, `homeassistant`, `tailscale-operator`, `adguard-dns` and one per app (`immich`, `vault`, `grafana`, ...). Otherwise the new ones come up as `immich-1` and so on, and every link breaks. Keep the Oracle VMs.

### 1. Proxmox host (`pve1`)

Install Proxmox VE with the hostname `pve1`, then put it on the tailnet, where OpenTofu looks for it:

```bash
curl -fsSL https://tailscale.com/install.sh | sh
tailscale up --ssh --hostname=pve1 --advertise-tags=tag:server
```

Bulk data (Immich library, backups, shared files) lives on an external USB drive (ext4, label `data`) mounted at `/mnt/data` and shared to the cluster over NFS.

```bash
mkdir -p /mnt/data
echo 'LABEL=data /mnt/data ext4 defaults,nofail,x-systemd.device-timeout=90s 0 2' >> /etc/fstab
mount -a
mkdir -p /mnt/data/immich/backups /mnt/data/shared /mnt/data/vaultwarden-backups /mnt/data/ha-backups /mnt/data/adguard-backups

apt install -y nfs-kernel-server
cat >> /etc/exports <<'EOF'
/mnt/data 192.168.1.17(rw,sync,no_subtree_check,no_root_squash,mp,fsid=101) 192.168.1.16(rw,sync,no_subtree_check,no_root_squash,mp,fsid=101)
/mnt/data/ha-backups 192.168.1.40(rw,sync,no_subtree_check,root_squash,mp=/mnt/data) 192.168.1.17(ro,sync,no_subtree_check,mp=/mnt/data) 192.168.1.16(ro,sync,no_subtree_check,mp=/mnt/data)
EOF

# Start NFS only after the drive is mounted (it's slow to appear after a power cut)
mkdir -p /etc/systemd/system/nfs-server.service.d
printf '[Unit]\nRequiresMountsFor=/mnt/data\n' > /etc/systemd/system/nfs-server.service.d/wait-for-usb.conf
systemctl daemon-reload && systemctl restart nfs-server && exportfs -v
```

**If the drive is new or empty,** bring the backups back from B2 now, before the cluster starts: its nightly jobs overwrite these folders with whatever the new, empty apps hold.

```bash
apt install -y restic
read -rp  'B2 key ID: ' B2_ACCOUNT_ID
read -rsp 'B2 key: ' B2_ACCOUNT_KEY; echo
read -rp  'restic repository (b2:<bucket>:homelab): ' RESTIC_REPOSITORY
read -rsp 'restic password: ' RESTIC_PASSWORD; echo
export B2_ACCOUNT_ID B2_ACCOUNT_KEY RESTIC_REPOSITORY RESTIC_PASSWORD

r() { restic restore "latest:/backup/$1" --host homelab --no-lock --target "/mnt/data/$2"; }
r immich-db      immich/backups
r vaultwarden    vaultwarden-backups
r home-assistant ha-backups
r adguard        adguard-backups
```

Then set the ownership, on a new drive or an old one (`restic restore` resets it):

```bash
chown 1000:1000   /mnt/data/shared                                                    # Copyparty
chown 1000:65534  /mnt/data/vaultwarden-backups && chmod 750  /mnt/data/vaultwarden-backups
chown 65534:65534 /mnt/data/ha-backups          && chmod 755  /mnt/data/ha-backups
chown root:65534  /mnt/data/adguard-backups     && chmod 2750 /mnt/data/adguard-backups # setgid: the restic job reads by group
chmod 755 /mnt/data/immich/backups
```

The router has DHCP reservations for `pve1` (.50), the Talos nodes (.16, .17) and Home Assistant (.40); the exports depend on them.

`mp` exports only while the drive is mounted, so an unplugged drive never lets uploads fill the host disk.

Read-only API user for the Prometheus exporter (put the token value into `infrastructure/pve-exporter/token.sops.yaml`):

```bash
pveum user add prometheus@pve --comment "Prometheus exporter (read-only)"
pveum aclmod / -user prometheus@pve -role PVEAuditor
pveum user token add prometheus@pve exporter --privsep 0
```

Login uses a Google OpenID Connect realm (`google`, default on the login page); `root@pam` stays as the break-glass login.

### 2. VMs

OpenTofu needs a Proxmox API token. On `pve1`:

```bash
pveum user add terraform@pve --comment "OpenTofu"
pveum aclmod /          -user terraform@pve -role PVEAuditor
pveum aclmod /vms       -user terraform@pve -role PVEVMAdmin
pveum aclmod /storage   -user terraform@pve -role PVEDatastoreUser
pveum aclmod /sdn/zones -user terraform@pve -role PVESDNUser # only needed to create VMs: lets them use vmbr0
pveum user token add terraform@pve tofu --privsep 0
```

The VMs start with empty disks. Download the Talos installer (same schematic and version as in step 3) for them to boot from:

```bash
wget -O /var/lib/vz/template/iso/talos-v1.14.0.iso \
  https://factory.talos.dev/image/ce4c980550dd2ab1b17bbf2b08801c7eb59418eafe8f279833297925d67c7515/v1.14.0/metal-amd64.iso
```

Then, from your laptop:

```bash
export PROXMOX_VE_API_TOKEN='terraform@pve!tofu=<secret>'
cd proxmox && tofu init
mv terraform.tfstate terraform.tfstate.old 2>/dev/null || true # a new host: forget the old VMs
tofu apply -var talos_iso=local:iso/talos-v1.14.0.iso
```

After step 3, once both nodes run from their disks, `tofu apply` without the variable removes the installer drive.

Home Assistant OS is a disk image rather than an installer. On `pve1`, write it over the VM's empty disk:

```bash
qm stop 100
V=$(wget -qO- https://version.home-assistant.io/stable.json | python3 -c 'import json, sys; print(json.load(sys.stdin)["hassos"]["ova"])')
wget "https://github.com/home-assistant/operating-system/releases/download/$V/haos_ova-$V.qcow2.xz" && unxz "haos_ova-$V.qcow2.xz"
qemu-img convert -n -O raw "haos_ova-$V.qcow2" "$(pvesm path "$(qm config 100 | sed -n 's/^scsi0: \([^,]*\).*/\1/p')")"
qm start 100
```

If the state file is lost but the VMs still exist, don't create them again: adopt them with `tofu import 'proxmox_virtual_environment_vm.homeassistant' pve1/100`, and the same for `...vm.talos["talos-cp-1"]` (`pve1/1111`) and `...vm.talos["talos-worker-1"]` (`pve1/1112`).

### 3. Talos cluster

Machine configs are generated from the encrypted secrets bundle and never committed (`talos/generated/` is ignored). Use the `talosctl` of the version below, and keep both versions in step with what the cluster runs (`kubectl get nodes -o wide`).

```bash
sops -d talos/talsecret.sops.yaml > /tmp/talsecret.yaml
talosctl gen config talos-proxmox-cluster https://192.168.1.16:6443 \
  --with-secrets /tmp/talsecret.yaml --output talos/generated --force \
  --kubernetes-version 1.37.0 \
  --install-image factory.talos.dev/metal-installer/ce4c980550dd2ab1b17bbf2b08801c7eb59418eafe8f279833297925d67c7515:v1.14.0
rm /tmp/talsecret.yaml

export TALOSCONFIG=talos/generated/talosconfig
talosctl apply-config --insecure -n 192.168.1.16 -f talos/generated/controlplane.yaml
talosctl apply-config --insecure -n 192.168.1.17 -f talos/generated/worker.yaml
talosctl bootstrap -n 192.168.1.16 -e 192.168.1.16
talosctl kubeconfig -n 192.168.1.16 -e 192.168.1.16
```

### 4. Flux

```bash
# the version Git runs, so Flux doesn't change it straight after
helm install flux-operator oci://ghcr.io/controlplaneio-fluxcd/charts/flux-operator \
  --version "$(sed -n 's/^ *tag: "\(.*\)"/\1/p' infrastructure/flux-operator/ocirepository.yaml)" --namespace flux-system --create-namespace --wait

kubectl create secret generic sops-age -n flux-system \
  --from-file=age.agekey=$HOME/.config/sops/age/keys.txt

kubectl apply -f clusters/homelab/flux-instance.yaml
```

Flux then installs everything else from `clusters/homelab/` in dependency order. Check progress with `kubectl get kustomizations,helmreleases -A`.

The `pve-exporter` stays down until its new token (step 1) is committed.

### 5. App data

Do this the same day. From 02:00 the nightly jobs save the new, empty apps to the drive: Immich adds a dump of its empty database, and Vaultwarden and AdGuard Home overwrite their backups.

**Vaultwarden and AdGuard Home**, from the drive into their volumes:

```bash
kubectl scale -n vaultwarden deploy/vaultwarden --replicas=0
kubectl scale -n adguard deploy/adguard --replicas=0

kubectl apply -f infrastructure/backups/restore/
kubectl wait -n vaultwarden job/vaultwarden-restore --for=condition=complete --timeout=2m
kubectl wait -n adguard job/adguard-restore --for=condition=complete --timeout=2m
kubectl delete -f infrastructure/backups/restore/

kubectl scale -n vaultwarden deploy/vaultwarden --replicas=1
kubectl scale -n adguard deploy/adguard --replicas=1
```

AdGuard's DNS service has a new tailnet address. Put it in `tailscale/dns.tf` and apply, which also undoes the public nameserver from step 0:

```bash
kubectl get svc -n adguard adguard-dns -o jsonpath='{.status.loadBalancer.ingress[*].ip}'
cd tailscale && tofu init && tofu apply
```

**Immich's database.** Immich's own restore page can't do this one: it connects as the `app` user, which may not create the vector extensions. Load the newest dump as `postgres` instead, into the same major version of Immich that made it (it is in the file name):

```bash
ssh root@pve1 'cat "$(ls -t /mnt/data/immich/backups/*.sql.gz | head -n 1)"' > /tmp/immich.sql.gz
gzip -t /tmp/immich.sql.gz

kubectl scale -n immich deploy/immich-server --replicas=0
{ echo 'SET client_min_messages = warning; DROP SCHEMA public CASCADE; CREATE SCHEMA public AUTHORIZATION pg_database_owner; GRANT ALL ON SCHEMA public TO app, public;'
  gunzip -c /tmp/immich.sql.gz; } |
  kubectl exec -i -n immich immich-database-1 -c postgres -- \
    psql -d app -q -v ON_ERROR_STOP=1 --single-transaction -o /dev/null && echo "RESTORE OK"
kubectl scale -n immich deploy/immich-server --replicas=1
rm /tmp/immich.sql.gz
```

It is one transaction: after an error nothing has changed, and it can be run again. If it prints an `ERROR` and then hangs, press Ctrl+C. If the photos survived but their thumbnails didn't, run the *Generate Thumbnails* job for missing ones in Immich's admin pages.

**Home Assistant.** Open `http://192.168.1.40:8123`, choose *Restore from backup* instead of creating an account, and upload the newest `.tar` from `/mnt/data/ha-backups`. It asks for the backup encryption key.

**By hand:** sign the Claude agent in again (`apps/claude-agent/helmrelease.yaml`), and set a login in Backrest.
