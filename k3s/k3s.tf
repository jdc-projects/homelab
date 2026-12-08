locals {
  rancher_directory       = "/etc/rancher"
  k3s_directory           = "${local.rancher_directory}/k3s"
  kubelet_config_location = "${local.k3s_directory}/kubelet.config"
}

resource "ssh_resource" "k3s_provisioning" {
  host        = var.k3s_ip_address
  user        = var.k3s_username
  private_key = var.k3s_ssh_private_key

  file {
    content     = <<-EOF
      apiVersion: kubelet.config.k8s.io/v1beta1
      kind: KubeletConfiguration
      maxPods: 500
    EOF
    destination = local.kubelet_config_location
  }

  file {
    content     = <<-EOF
      tls-san:
        - "kubernetes.${var.server_base_domain}"
      disable:
        - "traefik"
        - "local-storage"
      # CNI is provided by Calico (see iac/calico/), NOT k3s's bundled flannel.
      # flannel-backend=none disables flannel entirely; disable-network-policy
      # disables k3s's network-policy controller so it doesn't conflict with
      # Calico's. Calico brings its own IPAM (block-based) so the per-node
      # podCIDR is no longer a capacity limit. See k3s/README.md for the
      # migration + restore flow (Calico must be installed before pods schedule).
      flannel-backend: none
      disable-network-policy: true
      cluster-cidr: "10.42.0.0/16"
      service-cidr: "10.43.0.0/16"
      service-node-port-range: "27000-32767"
      cluster-dns: "10.43.0.10"
      cluster-domain: "cluster.local"
      advertise-address: "${var.k3s_ip_address}"
      cluster-init: true
      kubelet-arg: "config=${local.kubelet_config_location}"
      # Expose embedded etcd metrics as plaintext HTTP so Prometheus can scrape
      # them without TLS certs. `etcd-expose-metrics` enables the listener but
      # binds to 127.0.0.1 only; the etcd-arg below adds the node's LAN IP so
      # pods in the cluster network can reach it. Localhost is kept for
      # node-side debugging. Required for iac/prometheus/ ScrapeConfig
      # discovery. Ref: https://docs.k3s.io/cli/server
      etcd-expose-metrics: true
      etcd-arg:
        - "listen-metrics-urls=http://127.0.0.1:2381,http://${var.k3s_ip_address}:2381"
      # Leader election for the embedded controller-manager and scheduler. On
      # a single server it decides only one thing: whether k3s restarts
      # itself. When etcd stalls (slow disk, see "Known limitation" in
      # README.md) the controller-manager cannot renew its lease within the
      # default 10s, logs "leaderelection lost/stopped" and k3s exits for
      # systemd to restart. On 2026-12-08 a ~12s stall became a 65s restart;
      # k3s also restarted outside the update window on five other days of
      # the same fortnight, at times that coincide with heavy etcd stalls.
      # Give it 30s before giving up, so a short stall is ridden out.
      #
      # Constraints, or k3s fails to start: lease duration > renew deadline >
      # 1.2 x retry period (default 2s). Applied by the restart k3s_restart
      # triggers whenever this resource changes; check afterwards with:
      #   kubectl -n kube-system get lease kube-controller-manager kube-scheduler \
      #     -o custom-columns=NAME:.metadata.name,LEASE:.spec.leaseDurationSeconds
      # (15 before, 45 after).
      kube-controller-manager-arg:
        - "leader-elect-lease-duration=45s"
        - "leader-elect-renew-deadline=30s"
      kube-scheduler-arg:
        - "leader-elect-lease-duration=45s"
        - "leader-elect-renew-deadline=30s"
    EOF
    destination = "${local.k3s_directory}/config.yaml"
  }

  file {
    content     = <<-EOF
      mirrors:
        ghcr.io:
          endpoint:
            - https://ghcr.io
      configs:
        ghcr.io:
          auth:
            token: ${var.ghcr_package_read_token}
    EOF
    destination = "${local.k3s_directory}/registries.yaml"
  }

  pre_commands = [
    "sudo mkdir -p ${local.k3s_directory}",
    "sudo chown -R k3s ${local.rancher_directory}",
  ]

  commands = [
    "curl -sfL https://get.k3s.io | sh -",
  ]

  timeout = "1m"
}

# k3s reads config.yaml, registries.yaml and kubelet.config only at start, and
# the installer does not restart it for their sake: get.k3s.io restarts the
# service only when the k3s binary, unit file or env file changed and
# otherwise prints "No change detected so skipping service start". So a new
# config.yaml sits on disk, unapplied, until something else restarts k3s
# (which cost an hour on 2026-12-08). Restart it here whenever
# k3s_provisioning changes, so applying the module applies its config.
resource "ssh_resource" "k3s_restart" {
  host        = var.k3s_ip_address
  user        = var.k3s_username
  private_key = var.k3s_ssh_private_key

  # The unit is Type=notify, so this returns once k3s reports ready (~65s
  # here). Pods keep running (KillMode=process). If k3s rejects the config
  # the restart fails, and so does this apply, rather than leaving the bad
  # file on disk unnoticed.
  timeout = "5m"

  commands = [
    "sudo systemctl restart k3s",
  ]

  depends_on = [
    ssh_resource.k3s_provisioning,
  ]

  lifecycle {
    replace_triggered_by = [
      ssh_resource.k3s_provisioning,
    ]
  }
}
