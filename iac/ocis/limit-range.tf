# Defaults for any resource a container leaves unset: the chart templates no
# resources for its init-chown-data init containers. Values a container does
# set are kept.
resource "kubernetes_limit_range_v1" "container_defaults" {
  metadata {
    name      = "container-defaults"
    namespace = kubernetes_namespace_v1.ocis.metadata[0].name
  }

  spec {
    limit {
      type = "Container"

      default_request = {
        cpu    = "10m"
        memory = "32Mi"
      }

      default = {
        cpu    = "500m"
        memory = "256Mi"
      }
    }
  }
}
