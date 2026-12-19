# Defaults for any resource a container leaves unset: chiefly charts that don't
# template resources for some containers (e.g. rustfs's init-step), and this
# module's own Jobs. Values a container does set are kept.
resource "kubernetes_limit_range_v1" "container_defaults" {
  metadata {
    name      = "container-defaults"
    namespace = kubernetes_namespace_v1.sentry.metadata[0].name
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
