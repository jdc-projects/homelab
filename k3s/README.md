# K3s Deployment

It would be nice to fully automate the provisioning of the K3s machine, but for now I'll put the instructions for it here.

## Instructions

1. Create a VM and install Ubuntu Server
2. Setup the SSH user (with the below commands), and take note of the private key (at /home/k3s/.ssh/ed25519)
   1. Add k3s user and change into its shell:
        ```sh
        sudo useradd k3s &&
        sudo mkhomedir_helper k3s &&
        sudo usermod -s /bin/bash k3s &&
        sudo echo -e "k3s ALL=(ALL) NOPASSWD: ALL" | sudo tee -a /etc/sudoers &&
        sudo su - k3s
        ```
   2. Setup k3s SSH keys:
        ```sh
        mkdir -p /home/k3s/.ssh &&
        ssh-keygen -f /home/k3s/.ssh/ed25519 -N '' -t ed25519 &&
        cat /home/k3s/.ssh/ed25519.pub  | sudo tee -a /home/k3s/.ssh/authorized_keys
        ```
3. Create 'terraform.tfvars' in this directory, and populate with the required values
4. Run OpenTofu in this directory
5. Get the kubeconfig values (at /etc/rancher/k3s/k3s.yaml)
7. Restart the server before deploying anything

## Applying changes to k3s's own config

k3s reads `config.yaml`, `registries.yaml` and `kubelet.config` only at
start, and the installer does not restart it for their sake: get.k3s.io
restarts the service only when the k3s binary, unit file or env file changed,
and otherwise prints "No change detected so skipping service start". So
`k3s_restart` in `k3s.tf` restarts k3s whenever `k3s_provisioning` changes.
Expect about 65s with no API server (pods keep running) and one
`K3sRestarted` email each time you apply a change to those files. If k3s
rejects the config, the apply fails rather than leaving it on disk.

## OS patching: unattended-upgrades

`unattended-upgrades.tf` makes the host's patching explicit (Ubuntu Server
enables most of it by default):

- Security updates (the `-security` pocket only) are installed daily by
  `unattended-upgrades`, by default around 06:00-07:00 UTC.
- **The node never reboots itself.** This is a single-node cluster, so a reboot
  takes everything down. Anything that needs a reboot to take effect (kernel,
  libc) raises `/var/run/reboot-required` instead.
- `node-update-status.timer` (every 30 min) publishes the pending state to
  node-exporter's textfile collector, where `iac/prometheus/` scrapes it:
  `node_reboot_required`, `node_kernel_upgrade_pending` and
  `node_service_restart_pending{unit=...}`. They are on the Trivy Operator
  Grafana dashboard, and `NodeRebootRequired` emails after 7 days.

To apply a pending reboot: `sudo reboot` (it is your call, nothing forces it).
Check what is pending with `cat /var/run/reboot-required.pkgs`.

Known behaviour on a day a core library (glibc, openssl, ...) is updated:

- `needrestart` (24.04 default) restarts services that used the old library,
  including `k3s.service`. Pods keep running, but the API server blips, and on
  24.04 it blips repeatedly: `needrestart` 3.6 blames k3s for the old library
  still mapped by `containerd-shim`, restarting k3s does not replace the
  shims, so it flags k3s again on the next dpkg run. Fixed in needrestart 3.9.
  Expect ~10-30 restarts over 20-30 minutes; `kubectl` and deploys may fail
  during that window.
- A `systemd-networkd` restart removes routes it did not create (Calico's
  per-pod routes, Tailscale's) until Calico and tailscaled re-add them.

Both are accepted as a few minutes of blip. If they ever need to go, the
options are a `needrestart` `override_rc` deferral for `k3s.service` and
`systemd-networkd.service`, or `ManageForeignRoutes=no` in
`/etc/systemd/networkd.conf.d/` so networkd stops flushing routes.

Container images are scanned separately by Trivy Operator
(`iac/trivy-operator/`); it cannot scan the host's OS packages.

## Built-in add-ons: coredns and metrics-server resources

coredns and metrics-server are k3s's packaged add-ons, deployed from
`/var/lib/rancher/k3s/server/manifests/` and re-applied by k3s on every start,
so edits to them don't stick. They keep k3s's own resources: coredns 100m /
70Mi requests with a 170Mi memory limit; metrics-server 100m / 70Mi requests
and no limits. Every other workload has requests and limits set in its `iac/`
module (see "Sizing requests and limits" in `AGENTS.md`). Changing these two
would mean disabling the add-on (`disable:` in `k3s.tf`) and deploying it from
an `iac/` module instead.

## CNI: Calico (flannel disabled)

k3s's bundled flannel is disabled (`flannel-backend: none`, `disable-network-policy:
true` in `config.yaml`); the CNI is **Calico**, installed by `iac/calico/`
(tigera-operator + an `Installation` CR with an IPPool over `10.42.0.0/16`, VXLAN).

Why: this cluster is single-node and flannel derives its per-node subnet from the
immutable `node.spec.podCIDR` (a `/24` = 254 IPs), which it outgrew at ~300 pods.
Calico runs its own block-based IPAM that ignores `podCIDR`, so the node draws
`/26` blocks on demand from the `10.42.0.0/16` pool — effectively unbounded within
the cluster CIDR. `calico-node` (and the tigera-operator) run `hostNetwork: true`,
so Calico self-bootstraps on a CNI-less node: k3s's control plane runs without a
CNI, the operator comes up hostNetwork, deploys `calico-node` (hostNetwork), which
installs the CNI plugin, and only then do normal pods get wired.

### Bootstrap / restore ordering

Calico is base-layer infrastructure: it must exist before any workload can
schedule. The deploy pipeline runs `deploy-calico` early, ahead of everything that
schedules pods. Two recovery paths both work:

- **etcd-snapshot restore** (k3s native): Calico's resources live in etcd, so they
  are restored with everything else; on k3s start the hostNetwork `calico-node`
  DaemonSet reinstalls the CNI. Requires `flannel-backend: none` to still be in
  `config.yaml` (it is — `k3s.tf` owns it).
- **Fresh install + Velero restore** (disaster recovery to new hardware): provision
  the node (k3s.tf) → apply `iac/calico` → run `iac/velero-restore`. Calico is
  excluded from Velero backups (it is re-provisioned, not restored).

### Switching a running node from flannel to Calico (one-off migration)

Full re-IP of every pod once; brief cluster-wide networking outage while Calico
comes up. Take an etcd snapshot first.

```sh
# 1. safety net
sudo k3s etcd-snapshot save --name pre-calico

# 2. config.yaml now has flannel-backend=none + disable-network-policy=true (from k3s.tf)
sudo systemctl restart k3s          # flannel stops; pods lose networking until Calico is up

# 3. install Calico (operator + Installation CR) — run from the iac/calico dir:
#    tofu apply -auto-approve
#    calico-node (hostNetwork) comes up, installs the CNI, pods re-IP.

# 4. verify
kubectl -n calico-system get pods
kubectl get pods -A -o wide   # pods now have 10.42.x IPs from Calico's pool
```

Rollback: revert `config.yaml` (drop `flannel-backend: none`) + restart k3s, or
restore the `pre-calico` snapshot (`k3s server --cluster-reset
--cluster-reset-restore-path=.../pre-calico-*`).

## Known limitation: etcd shares the root LV with CI I/O (accepted)

Layout: `/` (and so `/var/lib/rancher/k3s/server/db`, i.e. etcd) is a 200 GB XFS
LV on `md0` (RAID1 of 2× NVMe) with 731 GB free in the VG. The GitHub runner
`docker-data` emptyDirs (up to 20 × 20Gi, see `iac/github-org-runners/`) live
on the same filesystem. During runner bursts this pushes dm-0 write latency to
~125 ms (queue depth ~700) and etcd p99 fsync/commit to ~0.8 s, which trips
`etcdHighCommitDurations` and (as a symptom of the churn) the stock
`NodeMemoryMajorPagesFaults`. Memory is not involved — the box never drops
below ~26 GB available. Accepted for now; the cheap fix if that changes is a
dedicated LV on `vg0` for the etcd dir (no reboot, ~3 min control-plane blip,
`pvmove`-compatible with a dedicated NVMe later). ZFS is not a good target
(raidz1 SATA, no SLOG, runner work volumes already on that pool) and cgroup
I/O priority does not work through md RAID1.

A second instance, on 2026-12-08 at 15:27:47 UTC, shows the limit is not just
latency alerts. Trivy Operator's first scan (`iac/trivy-operator/`) finished
seven scan pods within seven seconds; the kubelet deleted their scratch,
each an unpacked image filesystem, and writes on etcd's volume went from
~600/s to ~4,700/s. etcd's WAL fsyncs stretched to 1.4-3.0s, applies to 5s,
the embedded controller-manager missed its leader lease ("leaderelection
lost/stopped"), and k3s exited with status 1 for systemd to restart: about
65s with no API server and ~15 controllers restarted afterwards. Trivy now
runs 2 scans at a time and has not reproduced it, but the exposure remains
for any burst of file deletion or creation on `/`.

It is also not rare. Over the 14 days to 2026-12-08, more than 0.1% of etcd's
WAL fsyncs took over a second in 350 minutes across 9 days (10.6% at the
worst, on the evening of 2 Dec), and k3s restarted outside the 06:00-08:00
update window on 6 of those days, at times that line up with the worst of it:
9 restarts between 19:33 and 21:15 on 2 Dec alone (27 restarts in all over
the fortnight, 19 of them off-window).

What is in place:

- **Ride out short stalls** (`k3s.tf`): the controller-manager and scheduler
  now take 30s to give up their leader lease instead of 10s, so a stall like
  2026-12-08's ~12s no longer has to become a 65s restart.
- **Know when it restarts anyway** (`iac/prometheus/rules/k3s.yaml`):
  `K3sRestarted` emails on any k3s restart outside the 06:00-08:00 UTC update
  window. Checked against two weeks of history: 13 episodes covering all 19
  off-window restarts (ones minutes apart merge), none for the eight
  update-time ones.

Not in place: **etcd on its own LV**, which fixes the cause rather than the
symptom. A separate filesystem keeps etcd's fsyncs out of the root
filesystem's journal, which is what stretched them to seconds. It is a manual
procedure rather than Tofu, deliberately: it stops the control plane and
moves the cluster's state, every Tofu state included, and a half-finished
automated step would be worse than doing it by hand. About three minutes with
no API server; pods keep running. Run it on the node, when you can watch it.

### Runbook: move etcd onto its own LV

```sh
# 0. Check what the rest assumes.
sudo ls /var/lib/rancher/k3s/server/db           # expect: etcd  snapshots
sudo du -sh /var/lib/rancher/k3s/server/db/etcd  # well under 20G
sudo vgs vg0                                     # plenty free
mkfs.xfs --version && rsync --version | head -1  # else: sudo apt install -y xfsprogs rsync

# 1. Snapshot etcd while it is running (kept in server/db/snapshots).
sudo k3s etcd-snapshot save --name pre-etcd-lv && sudo k3s etcd-snapshot ls | tail -3

# 2. Stop k3s. Pods keep running; the API is down from here.
sudo systemctl stop k3s

# 3. Create the LV and copy etcd onto it.
sudo lvcreate -L 20G -n etcd vg0
sudo mkfs.xfs /dev/vg0/etcd
sudo mkdir -p /mnt/etcd-new && sudo mount /dev/vg0/etcd /mnt/etcd-new
sudo rsync -aHX /var/lib/rancher/k3s/server/db/etcd/ /mnt/etcd-new/
sudo du -s --apparent-size /var/lib/rancher/k3s/server/db/etcd /mnt/etcd-new   # must match
sudo umount /mnt/etcd-new

# 4. Mount it at etcd's path, persistently, and start k3s.
sudo mv /var/lib/rancher/k3s/server/db/etcd /var/lib/rancher/k3s/server/db/etcd.old
sudo mkdir /var/lib/rancher/k3s/server/db/etcd
echo "UUID=$(sudo blkid -s UUID -o value /dev/vg0/etcd) /var/lib/rancher/k3s/server/db/etcd xfs defaults,noatime 0 0" | sudo tee -a /etc/fstab
sudo mount /var/lib/rancher/k3s/server/db/etcd && findmnt /var/lib/rancher/k3s/server/db/etcd
sudo systemctl start k3s
```

Then, from a machine with the kubeconfig: `kubectl get --raw /readyz` answers
`ok`, and `kubectl -n kube-system get lease kube-controller-manager` shows a
holder. After a few days, `sudo rm -rf /var/lib/rancher/k3s/server/db/etcd.old`.

Notes:

- The fstab entry has no `nofail` on purpose. If the LV ever fails to mount at
  boot, the boot should stop there: otherwise k3s would start an empty etcd in
  its place.
- Snapshots stay on the root LV; only the live database moves. 20G is ample
  for it.
- The same disks still serve `/`. A metadata storm there no longer holds
  etcd's fsyncs through the journal, but the raw device is still shared; if
  stalls persist, the next step is a dedicated NVMe, which the LV is
  `pvmove`-compatible with.
- Rollback: stop k3s, `umount` the path, delete the fstab line, `mv` the
  `.old` directory back, start k3s. The `pre-etcd-lv` snapshot covers the
  worse case.


