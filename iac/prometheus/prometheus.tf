# https://github.com/prometheus-community/helm-charts/tree/main/charts/kube-prometheus-stack
#
# Installs the Prometheus instance, Alertmanager, node-exporter and
# kube-state-metrics. The operator + CRDs are in iac/prometheus-operator/.
#
# This release provides INFRASTRUCTURE ONLY - no rules or dashboards. Those
# are managed separately:
#   - PrometheusRules: iac/prometheus/rules/ (via prometheusrules.tf)
#   - Grafana dashboards: iac/prometheus/dashboards/ (via grafana-dashboards.tf)
#
# On K3s the control plane components (apiserver, controller-manager, scheduler,
# kube-proxy) are bundled into one process. Their metrics are collected via
# custom ScrapeConfigs in scrapeconfigs.tf, not the chart's ServiceMonitors.
# All chart-provided cluster-component monitors are disabled.

locals {
  # Size of the Prometheus TSDB PVC (Gi). retentionSize is derived from this so
  # the byte cap always tracks the volume: if the PVC is ever resized, both
  # values move together. At ~0.7GiB/day ingestion, 30d retention needs ~21GiB
  # of blocks, plus WAL/compaction headroom - 60Gi leaves ~2x margin.
  prometheus_db_storage_gib = 60
}

resource "helm_release" "kube_prometheus_stack" {
  name = "kube-prometheus-stack"

  repository = "https://prometheus-community.github.io/helm-charts"
  chart      = "kube-prometheus-stack"
  version    = data.terraform_remote_state.prometheus_operator.outputs.kube_prometheus_stack_version

  namespace = kubernetes_namespace_v1.prometheus.metadata[0].name

  timeout = 600

  skip_crds = true

  set = [
    # Operator + CRDs owned by iac/prometheus-operator/.
    {
      name  = "prometheusOperator.enabled"
      value = "false"
    },
    # Instance + exporters.
    {
      name  = "prometheus.enabled"
      value = "true"
    },
    {
      name  = "alertmanager.enabled"
      value = "true"
    },
    {
      name  = "nodeExporter.enabled"
      value = "true"
    },
    {
      name  = "kubeStateMetrics.enabled"
      value = "true"
    },
    # Rules and dashboards are managed in OpenTofu, not by the chart.
    {
      name  = "defaultRules.create"
      value = "false"
    },
    {
      name  = "grafana.enabled"
      value = "false"
    },
    {
      name  = "grafana.forceDeployDashboards"
      value = "false"
    },
    # All cluster-component monitors disabled - ScrapeConfigs in
    # scrapeconfigs.tf handle kubelet, etcd and coredns.
    {
      name  = "kubeApiServer.enabled"
      value = "false"
    },
    {
      name  = "kubelet.enabled"
      value = "false"
    },
    {
      name  = "kubeControllerManager.enabled"
      value = "false"
    },
    {
      name  = "coreDns.enabled"
      value = "false"
    },
    {
      name  = "kubeEtcd.enabled"
      value = "false"
    },
    {
      name  = "kubeScheduler.enabled"
      value = "false"
    },
    {
      name  = "kubeProxy.enabled"
      value = "false"
    },
    # Discover ServiceMonitors/PodMonitors/Rules/ScrapeConfigs cluster-wide.
    {
      name  = "prometheus.prometheusSpec.serviceMonitorSelectorNilUsesHelmValues"
      value = "false"
    },
    {
      name  = "prometheus.prometheusSpec.podMonitorSelectorNilUsesHelmValues"
      value = "false"
    },
    {
      name  = "prometheus.prometheusSpec.ruleSelectorNilUsesHelmValues"
      value = "false"
    },
    {
      name  = "prometheus.prometheusSpec.probeSelectorNilUsesHelmValues"
      value = "false"
    },
    {
      name  = "prometheus.prometheusSpec.scrapeConfigSelectorNilUsesHelmValues"
      value = "false"
    },
    # Retention.
    {
      name  = "prometheus.prometheusSpec.retention"
      value = "30d"
    },
    # node-exporter textfile collector. Host timers drop *.prom files into
    # this directory for node-exporter to serve (currently only
    # k3s/unattended-upgrades.tf: node_reboot_required and friends). The
    # directory is created on demand (DirectoryOrCreate) and mounted read-only;
    # node-exporter runs as uid 65534, so writers must keep files world-readable.
    {
      name  = "prometheus-node-exporter.extraArgs[0]"
      value = "--collector.textfile.directory=/var/lib/node_exporter/textfile_collector"
    },
    {
      name  = "prometheus-node-exporter.extraHostVolumeMounts[0].name"
      value = "textfile-dir"
    },
    {
      name  = "prometheus-node-exporter.extraHostVolumeMounts[0].hostPath"
      value = "/var/lib/node_exporter/textfile_collector"
    },
    {
      name  = "prometheus-node-exporter.extraHostVolumeMounts[0].mountPath"
      value = "/var/lib/node_exporter/textfile_collector"
    },
    {
      name  = "prometheus-node-exporter.extraHostVolumeMounts[0].readOnly"
      value = "true"
    },
    {
      name  = "prometheus-node-exporter.extraHostVolumeMounts[0].type"
      value = "DirectoryOrCreate"
    },
    # Enable the remote-write receiver so the OTel collector can push
    # OTLP-sourced metrics via its prometheusremotewrite exporter.
    {
      name  = "prometheus.prometheusSpec.enableRemoteWriteReceiver"
      value = "true"
    },
    # Storage class mirrors iac/grafana/loki.tf.
    {
      name  = "prometheus.prometheusSpec.storageSpec.volumeClaimTemplate.spec.storageClassName"
      value = "openebs-zfs-localpv-random-no-backup"
    },
    {
      name  = "prometheus.prometheusSpec.storageSpec.volumeClaimTemplate.spec.accessModes[0]"
      value = "ReadWriteOnce"
    },
    {
      name  = "prometheus.prometheusSpec.storageSpec.volumeClaimTemplate.spec.resources.requests.storage"
      value = "${local.prometheus_db_storage_gib}Gi"
    },
    # Hard byte cap on the TSDB dir, kept 1Gi under the PVC: Prometheus drops
    # oldest blocks before the disk can fill, trading retention for uptime
    # instead of deadlocking on a full WAL (which took monitoring down for
    # ~10h on 2026-09-09).
    {
      name  = "prometheus.prometheusSpec.retentionSize"
      value = "${local.prometheus_db_storage_gib - 1}GiB"
    },
    # Alertmanager storage (small - only stores silences + notification state).
    {
      name  = "alertmanager.alertmanagerSpec.storage.volumeClaimTemplate.spec.storageClassName"
      value = "openebs-zfs-localpv-random-no-backup"
    },
    {
      name  = "alertmanager.alertmanagerSpec.storage.volumeClaimTemplate.spec.accessModes[0]"
      value = "ReadWriteOnce"
    },
    {
      name  = "alertmanager.alertmanagerSpec.storage.volumeClaimTemplate.spec.resources.requests.storage"
      value = "5Gi"
    },
    # Alertmanager's config (SMTP password included) lives in a Secret managed
    # in alertmanager-config.tf, not in this release's values, which the helm
    # provider prints in full. Tell the chart not to render its own config
    # Secret, and point the Alertmanager CR at ours.
    {
      name  = "alertmanager.alertmanagerSpec.useExistingSecret"
      value = "true"
    },
    {
      name  = "alertmanager.alertmanagerSpec.configSecret"
      value = kubernetes_secret_v1.alertmanager_config.metadata[0].name
    },
    # Notification templates; see alertmanager-templates.tf.
    {
      name  = "alertmanager.alertmanagerSpec.configMaps[0]"
      value = kubernetes_config_map_v1.alertmanager_templates.metadata[0].name
    },
  ]

  # No `values`: anything there is shown verbatim by plan and apply. The one
  # thing that was, the Alertmanager config, is now a Secret; see
  # alertmanager-config.tf.

  # The Secret has to exist before the chart stops rendering its own.
  depends_on = [kubernetes_secret_v1.alertmanager_config]

  # Requests ~ 7-day p95, limits ~ 1.5x the 30-day peak.
  values = [
    yamlencode({
      prometheus = {
        # The kubelet ScrapeConfigs use our own token Secret (scrapeconfigs.tf),
        # so skip the chart's extra non-expiring one.
        serviceAccount = {
          createTokenSecret = false
        }
        prometheusSpec = {
          resources = {
            requests = { cpu = "500m", memory = "6Gi" }
            limits   = { cpu = "5", memory = "12Gi" }
          }
        }
      }
      alertmanager = {
        alertmanagerSpec = {
          resources = {
            requests = { cpu = "10m", memory = "64Mi" }
            limits   = { cpu = "200m", memory = "128Mi" }
          }
        }
      }
      "kube-state-metrics" = {
        resources = {
          requests = { cpu = "30m", memory = "96Mi" }
          limits   = { cpu = "250m", memory = "256Mi" }
        }
      }
      "prometheus-node-exporter" = {
        resources = {
          requests = { cpu = "60m", memory = "48Mi" }
          limits   = { cpu = "2500m", memory = "128Mi" }
        }
      }
    }),
  ]
}
