resource "kubernetes_config_map_v1" "homepage_env" {
  metadata {
    name      = "homepage"
    namespace = kubernetes_namespace_v1.homepage.metadata[0].name
  }

  data = {
    NODE_ENV               = "production"
    LOG_TARGETS            = "stdout"
    HOMEPAGE_ALLOWED_HOSTS = "apps.${var.server_base_domain}"
  }
}

resource "kubernetes_secret_v1" "homepage_env" {
  metadata {
    name      = "homepage"
    namespace = kubernetes_namespace_v1.homepage.metadata[0].name
  }

  data = {
  }
}

resource "kubernetes_deployment_v1" "homepage" {
  metadata {
    name      = "homepage"
    namespace = kubernetes_namespace_v1.homepage.metadata[0].name
  }

  # Instrumentation CR must exist before a pod is admitted, else the operator's
  # injection webhook has nothing to inject (cold-apply race).
  depends_on = [kubernetes_manifest.homepage_instrumentation]

  spec {
    replicas = 1

    selector {
      match_labels = {
        app = "homepage"
      }
    }

    template {
      metadata {
        labels = {
          app = "homepage"
        }

        annotations = {
          # Rolls the pod when its config changes: the new pod has to be ready
          # before the old one goes (replace_triggered_by deleted it first).
          "checksum/config"                                = nonsensitive(sha256(jsonencode([kubernetes_config_map_v1.homepage_config_yamls.data, kubernetes_config_map_v1.homepage_env.data, kubernetes_secret_v1.homepage_env.data])))
          "instrumentation.opentelemetry.io/inject-nodejs" = "true"
        }
      }

      spec {
        service_account_name            = kubernetes_service_account_v1.homepage.metadata[0].name
        automount_service_account_token = true

        container {
          image = "ghcr.io/gethomepage/homepage:v2.9.1"
          name  = "homepage"

          env_from {
            config_map_ref {
              name = kubernetes_config_map_v1.homepage_env.metadata[0].name
            }
          }

          env_from {
            secret_ref {
              name = kubernetes_secret_v1.homepage_env.metadata[0].name
            }
          }

          volume_mount {
            name       = "config-yamls"
            mount_path = "/app/config"
          }

          # Holds the other two probes off until the app is up (max 120s).
          startup_probe {
            http_get {
              path = "/api/healthcheck"
              port = 3000

              http_header {
                name  = "Host"
                value = kubernetes_config_map_v1.homepage_env.data.HOMEPAGE_ALLOWED_HOSTS
              }
            }

            period_seconds    = 2
            timeout_seconds   = 2
            failure_threshold = 60
          }

          readiness_probe {
            http_get {
              path = "/api/healthcheck"
              port = 3000

              http_header {
                name  = "Host"
                value = kubernetes_config_map_v1.homepage_env.data.HOMEPAGE_ALLOWED_HOSTS
              }
            }

            period_seconds    = 5
            timeout_seconds   = 3
            failure_threshold = 3
          }

          liveness_probe {
            http_get {
              path = "/api/healthcheck"
              port = 3000

              http_header {
                name  = "Host"
                value = kubernetes_config_map_v1.homepage_env.data.HOMEPAGE_ALLOWED_HOSTS
              }
            }

            period_seconds    = 10
            timeout_seconds   = 5
            failure_threshold = 6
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
              cpu    = "15m"
              memory = "192Mi"
            }

            limits = {
              cpu    = "400m"
              memory = "384Mi"
            }
          }
        }

        volume {
          name = "config-yamls"

          config_map {
            name = kubernetes_config_map_v1.homepage_config_yamls.metadata[0].name
          }
        }
      }
    }
  }
}

module "homepage_ingress" {
  source = "../modules/ingress"

  name        = "homepage"
  namespace   = kubernetes_namespace_v1.homepage.metadata[0].name
  domain      = kubernetes_config_map_v1.homepage_env.data.HOMEPAGE_ALLOWED_HOSTS
  target_port = 3000
  selector = {
    app = "homepage"
  }

  auth_mode = "oidc-interactive"

  homepage = null # the dashboard itself
}
