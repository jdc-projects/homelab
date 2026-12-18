# Defaults for containers that set no resources of their own: chiefly charts
# that don't template resources for some containers (e.g. rustfs's init-step).
# Containers with explicit values are unaffected.
resource "kubernetes_limit_range_v1" "container_defaults" {
  metadata {
    name      = "container-defaults"
    namespace = kubernetes_namespace.outline.metadata[0].name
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
