# OS patching: security updates are installed daily by unattended-upgrades,
# but this is a single-node cluster, so the node never reboots itself.
#
# What happens on a day a core library (glibc, openssl, ...) gets a security
# update - by default around 06:00-07:00 UTC:
#   - needrestart (Ubuntu 24.04 default) restarts services that were using the
#     updated library, including k3s.service. Pods keep running, but the API
#     server blips, and on 24.04 it blips repeatedly: needrestart there blames
#     k3s for the old library still mapped by containerd-shim, restarting k3s
#     does not replace the shims, so it flags k3s again on the next dpkg run.
#     A systemd-networkd restart also removes routes it did not create
#     (Calico's per-pod routes, Tailscale's) until they are re-added. Both are
#     accepted as a few minutes of blip rather than deferring services.
#   - Anything that needs a reboot to take effect (kernel, libc) only raises
#     /var/run/reboot-required. The timer below publishes it as
#     node_reboot_required, shown in the Trivy Operator Grafana dashboard and
#     emailed after 7 days (iac/prometheus/rules/node-updates.yaml).
#
# Docs: https://ubuntu.com/server/docs/how-to/software/automatic-updates/

locals {
  # node-exporter's textfile collector reads this directory (enabled in
  # iac/prometheus/prometheus.tf). Files must be world-readable: node-exporter
  # runs as uid 65534 and hostPath volumes are not chgrp'd to its fsGroup.
  node_exporter_textfile_dir = "/var/lib/node_exporter/textfile_collector"
}

resource "ssh_resource" "unattended_upgrades" {
  host        = var.k3s_ip_address
  user        = var.k3s_username
  private_key = var.k3s_ssh_private_key

  file {
    content     = <<-EOF
      APT::Periodic::Update-Package-Lists "1";
      APT::Periodic::Unattended-Upgrade "1";
    EOF
    destination = "20auto-upgrades"
  }

  # apt reads apt.conf.d in lexical order, so this file's settings override the
  # packaged 50unattended-upgrades. Origins are left at the default: the
  # security pocket only.
  file {
    content     = <<-EOF
      // Homelab overrides. Managed by OpenTofu: k3s/unattended-upgrades.tf.
      // Later files win, so these override the packaged 50unattended-upgrades.

      // Single-node cluster: a reboot takes everything down. Never reboot on
      // our own - node_reboot_required is published and alerted on instead.
      Unattended-Upgrade::Automatic-Reboot "false";

      // Drop kernels that are neither running nor the previous one.
      Unattended-Upgrade::Remove-Unused-Kernel-Packages "true";
    EOF
    destination = "52unattended-upgrades-local"
  }

  file {
    content     = <<-EOF
      #!/bin/sh
      # Publishes the host's pending-update state for node-exporter's textfile
      # collector (scraped by iac/prometheus/). Read-only: it never restarts,
      # upgrades or reboots anything. Installed by k3s/unattended-upgrades.tf
      # and run by node-update-status.timer.
      set -eu
      umask 022

      dir=${local.node_exporter_textfile_dir}
      out="$dir/node_updates.prom"
      tmp="$out.tmp.$$"

      # Ubuntu raises this when a package needs a reboot to take effect.
      reboot=0
      if [ -f /var/run/reboot-required ]; then
        reboot=1
      fi

      # needrestart in batch + list-only mode reports and never acts.
      #   NEEDRESTART-KSTA: 1 kernel current, 2 ABI-compatible upgrade pending,
      #                    3 kernel version upgrade pending.
      #   NEEDRESTART-SVC:  one line per service still running an outdated
      #                    binary or library. That includes k3s.service for as
      #                    long as containerd-shim maps the old library, which
      #                    only a reboot replaces.
      kernel=0
      services=""
      if nr_out=$(needrestart -b -r l 2>/dev/null); then
        ksta=$(printf '%s\n' "$nr_out" | sed -n 's/^NEEDRESTART-KSTA: //p')
        case "$ksta" in
          2 | 3) kernel=1 ;;
        esac
        services=$(printf '%s\n' "$nr_out" | sed -n 's/^NEEDRESTART-SVC: //p')
      fi

      # Write to a temp file and rename: node-exporter only reads *.prom, so it
      # never sees a half-written file.
      mkdir -p "$dir"
      {
        printf '# HELP node_reboot_required 1 if a package update needs a reboot to take effect (Ubuntu /var/run/reboot-required).\n'
        printf '# TYPE node_reboot_required gauge\n'
        printf 'node_reboot_required %s\n' "$reboot"
        printf '# HELP node_kernel_upgrade_pending 1 if a newer kernel is installed but not running (needrestart).\n'
        printf '# TYPE node_kernel_upgrade_pending gauge\n'
        printf 'node_kernel_upgrade_pending %s\n' "$kernel"
        printf '# HELP node_service_restart_pending 1 if the systemd unit is still running an outdated binary or library (needrestart).\n'
        printf '# TYPE node_service_restart_pending gauge\n'
        for svc in $services; do
          # The label is "unit", not "service": node-exporter is scraped
          # through a ServiceMonitor that attaches its own target label
          # "service", and a scraped label of the same name is demoted to
          # "exported_service" instead of winning.
          printf 'node_service_restart_pending{unit="%s"} 1\n' "$svc"
        done
      } > "$tmp"
      mv "$tmp" "$out"
    EOF
    destination = "node-update-status"
  }

  file {
    content     = <<-EOF
      [Unit]
      Description=Publish pending-update state (reboot / kernel / service restarts) for node-exporter
      After=local-fs.target

      [Service]
      Type=oneshot
      ExecStart=/usr/local/sbin/node-update-status
    EOF
    destination = "node-update-status.service"
  }

  file {
    content     = <<-EOF
      [Unit]
      Description=Refresh pending-update metrics every 30 minutes

      [Timer]
      OnBootSec=5min
      OnUnitActiveSec=30min
      AccuracySec=1min
      Unit=node-update-status.service

      [Install]
      WantedBy=timers.target
    EOF
    destination = "node-update-status.timer"
  }

  commands = [
    "sudo install -D -m 0644 ./20auto-upgrades /etc/apt/apt.conf.d/20auto-upgrades",
    "sudo install -D -m 0644 ./52unattended-upgrades-local /etc/apt/apt.conf.d/52unattended-upgrades-local",
    "sudo install -D -m 0755 ./node-update-status /usr/local/sbin/node-update-status",
    "sudo install -D -m 0644 ./node-update-status.service /etc/systemd/system/node-update-status.service",
    "sudo install -D -m 0644 ./node-update-status.timer /etc/systemd/system/node-update-status.timer",
    "sudo systemctl daemon-reload",
    "sudo systemctl enable --now node-update-status.timer",
    "rm -f ./20auto-upgrades ./52unattended-upgrades-local ./node-update-status ./node-update-status.service ./node-update-status.timer",
  ]

  depends_on = [
    ssh_resource.apt_packages,
  ]
}
