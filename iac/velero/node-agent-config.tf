# node-agent configuration, passed with --node-agent-configmap (the chart has
# no value for it). podResources applies to the data-mover and pod-volume
# backup/restore pods node-agent starts, which otherwise run with no
# resources. Observed: tiny median, peaks ~7 cores / ~690Mi. The CPU limit is
# held at 4 to keep node headroom; it only makes a large backup slower.
# https://velero.io/docs/main/data-movement-pod-resource-configuration/
resource "kubernetes_config_map_v1" "node_agent_config" {
  metadata {
    name      = "node-agent-config"
    namespace = kubernetes_namespace_v1.velero.metadata[0].name
  }

  data = {
    "node-agent-config.json" = jsonencode({
      podResources = {
        cpuRequest    = "50m"
        cpuLimit      = "4"
        memoryRequest = "128Mi"
        memoryLimit   = "1Gi"
      }
    })
  }
}
