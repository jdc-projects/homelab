locals {
  nightly_backup_name = "nightly"
}

resource "kubernetes_secret_v1" "velero_s3_secret" {
  metadata {
    name      = "velero-s3-secret"
    namespace = kubernetes_namespace_v1.velero.metadata[0].name
  }

  data = {
    cloud = <<-EOF
      [default]
      aws_access_key_id=${var.velero_s3_access_key_id}
      aws_secret_access_key=${var.velero_s3_secret_access_key}
    EOF
  }
}

resource "helm_release" "velero" {
  name = "velero"

  repository = "https://vmware-tanzu.github.io/helm-charts"
  chart      = "velero"
  version    = "12.2.5"

  namespace = kubernetes_namespace_v1.velero.metadata[0].name

  timeout = 300

  set = [
    # Requests ~ 7-day p95, limits ~ 1.5x the 30-day peak.
    {
      name  = "resources.requests.cpu"
      value = "15m"
    },
    {
      name  = "resources.requests.memory"
      value = "768Mi"
    },
    {
      name  = "resources.limits.cpu"
      value = "2"
    },
    {
      name  = "resources.limits.memory"
      value = "2Gi"
    },
    {
      name  = "initContainers[0].name"
      value = "velero-plugin-for-aws"
    },
    # v1.14.5 is the plugin release that pairs with velero 1.18 (the chart's
    # compatibility matrix: v1.14.x <-> v1.18.x), and it ships the fix the old
    # pin was waiting for: it only sets `x-amz-tagging` on PutObject when tags
    # are configured (#299), so Backblaze B2 and other strict S3-compatible
    # stores no longer reject the velero-backup.json upload with HTTP 400.
    # Upstream issue: https://github.com/velero-io/velero/issues/9931 (closed
    # as fixed). v1.15.0 is clean too but pairs with velero 1.19.
    {
      name  = "initContainers[0].image"
      value = "velero/velero-plugin-for-aws:v1.14.5"
    },
    {
      name  = "initContainers[0].imagePullPolicy"
      value = "IfNotPresent"
    },
    {
      name  = "initContainers[0].volumeMounts[0].mountPath"
      value = "/target"
    },
    {
      name  = "initContainers[0].volumeMounts[0].name"
      value = "plugins"
    },
    {
      name  = "initContainers[1].name"
      value = "kubevirt-velero-plugin"
    },
    {
      name  = "initContainers[1].image"
      value = "quay.io/kubevirt/kubevirt-velero-plugin:v0.9.0"
    },
    {
      name  = "initContainers[1].imagePullPolicy"
      value = "IfNotPresent"
    },
    {
      name  = "initContainers[1].volumeMounts[0].mountPath"
      value = "/target"
    },
    {
      name  = "initContainers[1].volumeMounts[0].name"
      value = "plugins"
    },
    {
      name  = "upgradeCRDs"
      value = "true"
    },
    # Plugin init containers only copy a binary into /plugins.
    {
      name  = "initContainers[0].resources.requests.cpu"
      value = "10m"
    },
    {
      name  = "initContainers[0].resources.requests.memory"
      value = "32Mi"
    },
    {
      name  = "initContainers[0].resources.limits.cpu"
      value = "500m"
    },
    {
      name  = "initContainers[0].resources.limits.memory"
      value = "256Mi"
    },
    {
      name  = "initContainers[1].resources.requests.cpu"
      value = "10m"
    },
    {
      name  = "initContainers[1].resources.requests.memory"
      value = "32Mi"
    },
    {
      name  = "initContainers[1].resources.limits.cpu"
      value = "500m"
    },
    {
      name  = "initContainers[1].resources.limits.memory"
      value = "256Mi"
    },
    {
      name  = "cleanUpCRDs"
      value = "false"
    },
    {
      name  = "configuration.backupStorageLocation[0].name"
      value = "backblaze"
    },
    {
      name  = "configuration.backupStorageLocation[0].provider"
      value = "aws"
    },
    {
      name  = "configuration.backupStorageLocation[0].bucket"
      value = var.velero_s3_bucket_name
    },
    {
      name  = "configuration.backupStorageLocation[0].prefix"
      value = "velero"
    },
    {
      name  = "configuration.backupStorageLocation[0].default"
      value = "true"
    },
    {
      name  = "configuration.backupStorageLocation[0].accessMode"
      value = var.is_restore_mode ? "ReadOnly" : "ReadWrite"
    },
    {
      name  = "configuration.backupStorageLocation[0].credential.name"
      value = kubernetes_secret_v1.velero_s3_secret.metadata[0].name
    },
    {
      name  = "configuration.backupStorageLocation[0].credential.key"
      value = "cloud"
    },
    {
      name  = "configuration.backupStorageLocation[0].config.region"
      value = var.velero_s3_region
    },
    {
      name  = "configuration.backupStorageLocation[0].config.s3ForcePathStyle"
      value = "true"
    },
    {
      name  = "configuration.backupStorageLocation[0].config.s3Url"
      value = var.velero_s3_url
    },
    {
      name  = "configuration.backupSyncPeriod"
      value = "10m"
    },
    {
      name  = "configuration.fsBackupTimeout"
      value = "23h"
    },
    {
      name  = "configuration.defaultBackupStorageLocation"
      value = "backblaze"
    },
    {
      name  = "configuration.defaultBackupTTL"
      value = "8760h"
    },
    {
      name  = "configuration.logLevel"
      value = "info"
    },
    {
      name  = "configuration.pluginDir"
      value = "/plugins"
    },
    {
      name  = "configuration.restoreOnlyMode"
      value = var.is_restore_mode ? "true" : "false"
    },
    {
      name  = "configuration.storeValidationFrequency"
      value = "10m"
    },
    {
      name  = "configuration.features"
      value = "EnableCSI"
    },
    {
      name  = "configuration.defaultSnapshotMoveData"
      value = "true"
    },
    {
      name  = "configuration.namespace"
      value = kubernetes_namespace_v1.velero.metadata[0].name
    },
    {
      name  = "configuration.defaultVolumesToFsBackup"
      value = "false"
    },
    {
      name  = "configuration.defaultRepoMaintainFrequency"
      value = "8h"
    },
    {
      name  = "credentials.existingSecret"
      value = kubernetes_secret_v1.velero_s3_secret.metadata[0].name
    },
    {
      name  = "snapshotsEnabled"
      value = "false"
    },
    {
      name  = "deployNodeAgent"
      value = "true"
    },
    {
      name  = "metrics.serviceMonitor.enabled"
      value = "true"
    },
    {
      name  = "metrics.nodeAgentPodMonitor.enabled"
      value = "true"
    },
    # node-agent only runs controllers: the data itself is moved by separate
    # data-mover / pod-volume pods (see node_agent_config). Its data says
    # 200m / 192Mi limits would do; 500m / 512Mi leaves room.
    {
      name  = "nodeAgent.resources.requests.cpu"
      value = "10m"
    },
    {
      name  = "nodeAgent.resources.requests.memory"
      value = "96Mi"
    },
    {
      name  = "nodeAgent.resources.limits.cpu"
      value = "500m"
    },
    {
      name  = "nodeAgent.resources.limits.memory"
      value = "512Mi"
    },
    {
      name  = "nodeAgent.extraArgs[0]"
      value = "--node-agent-configmap=${kubernetes_config_map_v1.node_agent_config.metadata[0].name}"
    },
    # Repository maintenance jobs (one per repository, every 8h, so several
    # can overlap): median ~190m / ~140Mi, peaks 4.6 cores / 1.46Gi. The CPU
    # limit is held at 2 to keep node headroom; it only makes maintenance
    # slower. keepLatestMaintenanceJobs restates the chart default, because
    # setting global.* here replaces the chart's global block.
    {
      name  = "configuration.repositoryMaintenanceJob.repositoryConfigData.global.keepLatestMaintenanceJobs"
      value = "3"
    },
    {
      name  = "configuration.repositoryMaintenanceJob.repositoryConfigData.global.podResources.cpuRequest"
      value = "200m"
    },
    {
      name  = "configuration.repositoryMaintenanceJob.repositoryConfigData.global.podResources.cpuLimit"
      value = "2"
      type  = "string"
    },
    {
      name  = "configuration.repositoryMaintenanceJob.repositoryConfigData.global.podResources.memoryRequest"
      value = "256Mi"
    },
    {
      name  = "configuration.repositoryMaintenanceJob.repositoryConfigData.global.podResources.memoryLimit"
      value = "2560Mi"
    },
  ]
}
