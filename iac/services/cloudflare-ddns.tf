resource "kubernetes_namespace_v1" "cloudflare_ddns" {
  metadata {
    name = "cloudflare-ddns"
  }
}

resource "kubernetes_secret_v1" "cloudflare_ddns_env" {
  metadata {
    name      = "cloudflare-ddns-env"
    namespace = kubernetes_namespace_v1.cloudflare_ddns.metadata[0].name
  }

  data = {
    CLOUDFLARE_API_TOKEN = var.cloudflare_ddns_token
  }
}

resource "kubernetes_config_map_v1" "cloudflare_ddns_env" {
  metadata {
    name      = "cloudflare-ddns-env"
    namespace = kubernetes_namespace_v1.cloudflare_ddns.metadata[0].name
  }

  data = {
    DOMAINS      = "*.${var.server_base_domain}"
    PROXIED      = "true"
    IP6_PROVIDER = "none"
  }
}

resource "kubernetes_deployment_v1" "cloudflare_ddns_deployment" {
  metadata {
    name      = "cloudflare-ddns"
    namespace = kubernetes_namespace_v1.cloudflare_ddns.metadata[0].name
  }

  spec {
    replicas = 1

    selector {
      match_labels = {
        app = "cloudflare-ddns"
      }
    }

    template {
      metadata {
        labels = {
          app = "cloudflare-ddns"
        }

        # Rolls the pod when its config changes: the new pod has to be ready
        # before the old one goes (replace_triggered_by deleted it first).
        annotations = {
          "checksum/config" = nonsensitive(sha256(jsonencode([kubernetes_secret_v1.cloudflare_ddns_env.data, kubernetes_config_map_v1.cloudflare_ddns_env.data])))
        }
      }

      spec {
        container {
          # No probes: a timer loop with no endpoint; it exits (and restarts) on failure.
          image = "favonia/cloudflare-ddns:1.16.2"
          name  = "cloudflare-ddns"

          env_from {
            secret_ref {
              name = kubernetes_secret_v1.cloudflare_ddns_env.metadata[0].name
            }
          }

          env_from {
            config_map_ref {
              name = kubernetes_config_map_v1.cloudflare_ddns_env.metadata[0].name
            }
          }

          resources {
            requests = {
              cpu    = "10m"
              memory = "16Mi"
            }

            limits = {
              cpu    = "200m"
              memory = "128Mi"
            }
          }
        }
      }
    }
  }
}
