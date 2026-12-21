locals {
  vaultwarden_domain = "vault.${var.server_base_domain}"
}

resource "kubernetes_config_map_v1" "vaultwarden_env" {
  metadata {
    name      = "vaultwarden"
    namespace = kubernetes_namespace_v1.vaultwarden.metadata[0].name
  }

  data = {
    WEBSOCKET_ENABLED        = "false" # this doesn't disable live sync, it just disables the old, separate websocket server
    EMERGENCY_ACCESS_ALLOWED = "false"
    SIGNUPS_ALLOWED          = "false"
    SIGNUPS_VERIFY           = "false"
    INVITATIONS_ALLOWED      = "true"
    PASSWORD_HINTS_ALLOWED   = "true"
    DOMAIN                   = "https://${local.vaultwarden_domain}"
    ROCKET_PORT              = "80"
    SMTP_HOST                = var.smtp_host
    SMTP_FROM                = "noreply@${var.server_base_domain}"
    SMTP_PORT                = var.smtp_port
    SMTP_SECURITY            = "force_tls"
    SMTP_USERNAME            = var.smtp_username
    PUSH_ENABLED             = "true"
    PUSH_RELAY_URI           = "https://push.bitwarden.${var.is_vaultwarden_push_data_region_us ? "com" : "eu"}"
    PUSH_IDENTITY_URI        = "https://identity.bitwarden.${var.is_vaultwarden_push_data_region_us ? "com" : "eu"}"
  }
}

resource "kubernetes_secret_v1" "vaultwarden_env" {
  metadata {
    name      = "vaultwarden"
    namespace = kubernetes_namespace_v1.vaultwarden.metadata[0].name
  }

  data = {
    SMTP_PASSWORD         = var.smtp_password
    ADMIN_TOKEN           = random_password.vaultwarden_admin_token.result
    DATABASE_URL          = "postgresql://${module.db.username}:${module.db.password}@${module.db.host}:5432/${module.db.database}"
    PUSH_INSTALLATION_ID  = var.vaultwarden_push_installation_id
    PUSH_INSTALLATION_KEY = var.vaultwarden_push_installation_key
  }
}

resource "kubernetes_deployment_v1" "vaultwarden_deployment" {
  metadata {
    name      = "vaultwarden"
    namespace = kubernetes_namespace_v1.vaultwarden.metadata[0].name
  }

  spec {
    replicas = 1

    selector {
      match_labels = {
        app = "vaultwarden"
      }
    }

    template {
      metadata {
        labels = {
          app = "vaultwarden"
        }

        # Rolls the pod when its config changes: the new pod has to be ready
        # before the old one goes (replace_triggered_by deleted it first).
        annotations = {
          "checksum/config" = nonsensitive(sha256(jsonencode([kubernetes_config_map_v1.vaultwarden_env.data, kubernetes_secret_v1.vaultwarden_env.data])))
        }
      }

      spec {
        container {
          image = "vaultwarden/server:1.37.5-alpine"
          name  = "vaultwarden"

          env_from {
            config_map_ref {
              name = kubernetes_config_map_v1.vaultwarden_env.metadata[0].name
            }
          }

          env_from {
            secret_ref {
              name = kubernetes_secret_v1.vaultwarden_env.metadata[0].name
            }
          }

          volume_mount {
            mount_path = "/data"
            name       = "vaultwarden-data"
          }

          # Holds the other two probes off until the app is up (max 60s).
          startup_probe {
            http_get {
              path = "/alive"
              port = 80
            }

            period_seconds    = 2
            timeout_seconds   = 2
            failure_threshold = 30
          }

          readiness_probe {
            http_get {
              path = "/alive"
              port = 80
            }

            period_seconds    = 5
            timeout_seconds   = 3
            failure_threshold = 3
          }

          liveness_probe {
            http_get {
              path = "/alive"
              port = 80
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
              cpu    = "10m"
              memory = "48Mi"
            }

            limits = {
              cpu    = "2"
              memory = "128Mi"
            }
          }
        }

        volume {
          name = "vaultwarden-data"

          persistent_volume_claim {
            claim_name = kubernetes_persistent_volume_claim_v1.vaultwarden.metadata[0].name
          }
        }
      }
    }
  }
}

module "vaultwarden_ingress" {
  source = "../modules/ingress"

  name      = "vaultwarden"
  namespace = kubernetes_namespace_v1.vaultwarden.metadata[0].name
  domain    = local.vaultwarden_domain

  target_port = kubernetes_config_map_v1.vaultwarden_env.data.ROCKET_PORT

  selector = {
    app = "vaultwarden"
  }

  homepage = {
    name        = "Vaultwarden"
    group       = "Apps"
    description = "Password manager"
    icon        = "vaultwarden.png"
  }
}

# The admin panel (/admin) is served on the same host as the public vault.
# Unlike cap, the vaultwarden admin surface is a single clean prefix, so we keep
# the main ingress public (users log in with their master password) and put OIDC
# in front of /admin only - defense in depth on top of ADMIN_TOKEN.
#
# The regex also covers /oidc/callback: the traefik-oidc-auth plugin redirects
# there after login, and that path must route through this same OIDC middleware
# or (with a public catch-all) the code would never exchange and login breaks.
# priority 100 beats the public catch-all (auto-priority) for these paths only.
module "vaultwarden_admin_ingress" {
  source = "../modules/ingress"

  name      = "vaultwarden-admin"
  namespace = kubernetes_namespace_v1.vaultwarden.metadata[0].name
  domain    = local.vaultwarden_domain

  # Reuse the service created by vaultwarden_ingress (named <name>-internal).
  existing_service_name      = "vaultwarden-internal"
  existing_service_namespace = kubernetes_namespace_v1.vaultwarden.metadata[0].name
  target_port                = 80

  auth_mode           = "oidc-interactive"
  keycloak_auth_realm = "primary"

  path_matcher = "PathRegexp"
  path         = "^/(admin(/.*)?|oidc/callback(/.*)?)$"

  priority = 100

  homepage = null # admin paths of the Vaultwarden host
}
