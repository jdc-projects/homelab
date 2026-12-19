locals {
  cap_domain = "cap.${var.server_base_domain}"
}

# Dashboard login key. Cap Standalone authenticates the admin dashboard at "/"
# via this single key (cookie session), in addition to the OIDC layer the
# ingress puts in front of it. Retrieve it with:
#   kubectl -n cap get secret cap-env -o jsonpath='{.data.ADMIN_KEY}' | base64 -d
resource "random_password" "cap_admin_key" {
  length  = 40
  numeric = true
  special = false
  upper   = true
}

resource "kubernetes_secret_v1" "cap_env" {
  metadata {
    name      = "cap-env"
    namespace = kubernetes_namespace_v1.cap.metadata[0].name
  }

  data = {
    ADMIN_KEY = random_password.cap_admin_key.result
    REDIS_URL = module.valkey.url
    # Cap matches CORS origins by exact string only (no wildcards/regex), so a
    # global allow-all is the safe default; lock each site key to its concrete
    # origin in the dashboard (Configuration tab) instead. See README.md.
    CORS_ORIGIN = "*"
    # Traefik sets X-Forwarded-For; Cap trusts it as-is, which is correct here
    # because the service is a ClusterIP only reachable via the ingress.
    RATELIMIT_IP_HEADER = "X-Forwarded-For"
  }
}

# Persistent storage for the optional IP-to-country/ASN GeoIP mmdb files that
# Cap downloads into /usr/src/app/data (UID 1000). The pod runs as UID/GID 1000
# with fsGroup 1000 (see the deployment) so the mount is writable by bun.
resource "kubernetes_persistent_volume_claim_v1" "cap_data" {
  metadata {
    name      = "cap-data"
    namespace = kubernetes_namespace_v1.cap.metadata[0].name
  }

  spec {
    access_modes = ["ReadWriteOnce"]

    resources {
      requests = {
        storage = "1Gi"
      }
    }

    storage_class_name = "openebs-zfs-localpv-random"
  }
}

resource "kubernetes_deployment_v1" "cap" {
  metadata {
    name      = "cap"
    namespace = kubernetes_namespace_v1.cap.metadata[0].name
  }

  spec {
    replicas = 1

    selector {
      match_labels = {
        app = "cap"
      }
    }

    template {
      metadata {
        labels = {
          app = "cap"
        }

        # Rolls the pod when its config changes: the new pod has to be ready
        # before the old one goes (replace_triggered_by deleted it first).
        annotations = {
          "checksum/config" = nonsensitive(sha256(jsonencode(kubernetes_secret_v1.cap_env.data)))
        }
      }

      spec {
        security_context {
          run_as_user  = 1000
          run_as_group = 1000
          fs_group     = 1000
        }

        container {
          # 3.1.17 bundles Bun 1.4.4 (brotli 1.2.1, GHSA-663w-cv8g-jj2p fix).
          image = "tiago2/cap:3.1.17"
          name  = "cap"

          env_from {
            secret_ref {
              name = kubernetes_secret_v1.cap_env.metadata[0].name
            }
          }

          port {
            container_port = 3000
            name           = "http"
          }

          volume_mount {
            name       = "cap-data"
            mount_path = "/usr/src/app/data"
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
              memory = "48Mi"
            }

            limits = {
              cpu    = "200m"
              memory = "128Mi"
            }
          }
        }

        volume {
          name = "cap-data"

          persistent_volume_claim {
            claim_name = kubernetes_persistent_volume_claim_v1.cap_data.metadata[0].name
          }
        }
      }
    }
  }
}
