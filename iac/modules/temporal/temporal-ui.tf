locals {
  temporal_ui_config = {
    TEMPORAL_ADDRESS              = "${var.name_prefix}:7233"
    TEMPORAL_UI_PORT              = "8080"
    TEMPORAL_CORS_ORIGINS         = var.cors_origins != null ? var.cors_origins : ""
    TEMPORAL_CSRF_COOKIE_INSECURE = "true"
  }
}

resource "kubernetes_config_map_v1" "temporal_ui_config" {
  metadata {
    name      = "${var.name_prefix}-ui-config"
    namespace = var.namespace
  }

  data = local.temporal_ui_config
}

resource "kubernetes_deployment_v1" "temporal_ui" {
  metadata {
    name      = "${var.name_prefix}-ui"
    namespace = var.namespace
  }

  spec {
    replicas = 1

    selector {
      match_labels = {
        app = "${var.name_prefix}-ui"
      }
    }

    template {
      metadata {
        labels = {
          app = "${var.name_prefix}-ui"
        }
      }

      spec {
        container {
          image = var.ui_image
          name  = "${var.name_prefix}-ui"

          env_from {
            config_map_ref {
              name = kubernetes_config_map_v1.temporal_ui_config.metadata[0].name
            }
          }

          port {
            container_port = 8080
          }

          startup_probe {
            http_get {
              path = "/healthz"
              port = 8080
            }
            period_seconds    = 2
            failure_threshold = 60
          }

          readiness_probe {
            http_get {
              path = "/healthz"
              port = 8080
            }
            period_seconds  = 5
            timeout_seconds = 3
          }

          liveness_probe {
            http_get {
              path = "/healthz"
              port = 8080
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
              cpu    = "50m"
              memory = "128Mi"
            }
            limits = {
              cpu    = "100m"
              memory = "256Mi"
            }
          }
        }
      }
    }
  }
}

resource "kubernetes_service_v1" "temporal_ui" {
  metadata {
    name      = "${var.name_prefix}-ui"
    namespace = var.namespace
  }

  spec {
    selector = {
      app = "${var.name_prefix}-ui"
    }

    port {
      port        = 8080
      target_port = 8080
    }
  }
}

module "temporal_ui_ingress" {
  count  = var.ui_domain != null ? 1 : 0
  source = var.ingress_module_source

  name                       = "${var.name_prefix}-ui"
  namespace                  = var.namespace
  domain                     = var.ui_domain
  existing_service_name      = kubernetes_service_v1.temporal_ui.metadata[0].name
  existing_service_namespace = var.namespace
  target_port                = 8080

  auth_mode           = "oidc-interactive"
  keycloak_auth_realm = "master"
  kubeconfig_path     = var.kubeconfig_path

  homepage = var.ui_homepage
}
