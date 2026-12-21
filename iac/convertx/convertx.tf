locals {
  convertx_domain = "convertx.${var.server_base_domain}"
}

resource "kubernetes_config_map_v1" "convertx_env" {
  metadata {
    name      = "convertx-env"
    namespace = kubernetes_namespace_v1.convertx.metadata[0].name
  }

  data = {
    ALLOW_UNAUTHENTICATED        = "true"
    UNAUTHENTICATED_USER_SHARING = "true"
    HIDE_HISTORY                 = "true"
    HTTP_ALLOWED                 = "true"
  }
}

resource "kubernetes_deployment_v1" "convertx" {
  metadata {
    name      = "convertx"
    namespace = kubernetes_namespace_v1.convertx.metadata[0].name
  }

  spec {
    replicas = 1

    selector {
      match_labels = {
        app = "convertx"
      }
    }

    template {
      metadata {
        labels = {
          app = "convertx"
        }

        # Rolls the pod when its config changes: the new pod has to be ready
        # before the old one goes (replace_triggered_by deleted it first).
        annotations = {
          "checksum/config" = nonsensitive(sha256(jsonencode(kubernetes_config_map_v1.convertx_env.data)))
        }
      }

      spec {
        container {
          image = "ghcr.io/c4illin/convertx:v0.20.0"
          name  = "convertx"

          env_from {
            config_map_ref {
              name = kubernetes_config_map_v1.convertx_env.metadata[0].name
            }
          }

          port {
            container_port = 3000
            name           = "http"
          }

          volume_mount {
            name       = "convertx-data"
            mount_path = "/app/data"
          }

          # Holds the other two probes off until the app is up (max 120s).
          startup_probe {
            http_get {
              path = "/"
              port = 3000
            }

            period_seconds    = 2
            timeout_seconds   = 2
            failure_threshold = 60
          }

          liveness_probe {
            http_get {
              path = "/"
              port = 3000
            }

            period_seconds    = 10
            timeout_seconds   = 5
            failure_threshold = 3
          }

          readiness_probe {
            http_get {
              path = "/"
              port = 3000
            }

            period_seconds    = 5
            timeout_seconds   = 3
            failure_threshold = 3
          }

          # Keep serving while Traefik drops this pod from its endpoints.
          lifecycle {
            pre_stop {
              exec {
                command = ["sleep", "5"]
              }
            }
          }

          resources {
            requests = {
              cpu    = "10m"
              memory = "64Mi"
            }

            limits = {
              cpu    = "2"
              memory = "4Gi"
            }
          }
        }

        # Ephemeral working storage for uploads, converted outputs and the
        # SQLite DB. No PVC: history is disabled and the app runs in anonymous
        # mode, so nothing needs to survive a pod restart. Auto-delete
        # (AUTO_DELETE_EVERY_N_HOURS, default 24h) reclaims files during the
        # pod's lifetime.
        volume {
          name = "convertx-data"

          empty_dir {}
        }
      }
    }
  }
}

module "convertx_ingress" {
  source = "../modules/ingress"

  name      = "convertx"
  namespace = kubernetes_namespace_v1.convertx.metadata[0].name
  domain    = local.convertx_domain

  target_port = 3000

  auth_mode = "oidc-interactive"

  selector = {
    app = "convertx"
  }

  homepage = {
    name        = "ConvertX"
    group       = "Apps"
    description = "File converter"
    icon        = "convertx.png"
  }
}
