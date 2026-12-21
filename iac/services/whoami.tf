resource "kubernetes_namespace_v1" "whoami" {
  metadata {
    name = "whoami"
  }
}

resource "kubernetes_deployment_v1" "whoami" {
  metadata {
    name      = "whoami"
    namespace = kubernetes_namespace_v1.whoami.metadata[0].name
  }

  spec {
    replicas = 1

    selector {
      match_labels = {
        app = "whoami"
      }
    }

    template {
      metadata {
        labels = {
          app = "whoami"
        }
      }

      spec {
        container {
          image = "traefik/whoami:v1.12.0"
          name  = "whoami"

          # Holds the other two probes off until the app is up (max 30s).
          startup_probe {
            http_get {
              path = "/health"
              port = 80
            }

            period_seconds    = 2
            timeout_seconds   = 2
            failure_threshold = 15
          }

          readiness_probe {
            http_get {
              path = "/health"
              port = 80
            }

            period_seconds    = 5
            timeout_seconds   = 3
            failure_threshold = 3
          }

          liveness_probe {
            http_get {
              path = "/health"
              port = 80
            }

            period_seconds    = 10
            timeout_seconds   = 5
            failure_threshold = 6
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

module "whoami_ingress" {
  source = "../modules/ingress"

  name        = "whoami"
  namespace   = kubernetes_namespace_v1.whoami.metadata[0].name
  domain      = "whoami.${var.server_base_domain}"
  target_port = 80
  selector = {
    app = "whoami"
  }

  auth_mode = "oidc-interactive"

  homepage = null # test service
}
