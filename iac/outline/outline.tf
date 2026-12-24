locals {
  outline_domain = "notes.${var.server_base_domain}"
}

resource "kubernetes_config_map_v1" "outline_env" {
  metadata {
    name      = "outline-env"
    namespace = kubernetes_namespace_v1.outline.metadata[0].name
  }

  data = {
    NODE_ENV                     = "production"
    URL                          = "https://${local.outline_domain}"
    PORT                         = 3000
    AWS_ACCESS_KEY_ID            = module.rustfs.access_key
    AWS_REGION                   = "us-east-1"
    AWS_S3_UPLOAD_BUCKET_URL     = "https://${local.rustfs_domain}/${local.rustfs_bucket_name}"
    AWS_S3_ACCELERATE_URL        = "https://${local.rustfs_domain}/${local.rustfs_bucket_name}"
    AWS_S3_UPLOAD_BUCKET_NAME    = local.rustfs_bucket_name
    AWS_S3_FORCE_PATH_STYLE      = "true"
    FILE_STORAGE                 = "s3"
    FILE_STORAGE_LOCAL_ROOT_DIR  = "/var/lib/outline/data" # shouldn't be needed since we're using S3 (rustfs), but set it just in case
    FILE_STORAGE_UPLOAD_MAX_SIZE = 1000000000              # 1G
    OIDC_CLIENT_ID               = keycloak_openid_client.outline.client_id
    OIDC_AUTH_URI                = data.terraform_remote_state.keycloak.outputs.keycloak_auth_url
    OIDC_TOKEN_URI               = data.terraform_remote_state.keycloak.outputs.keycloak_token_url
    OIDC_USERINFO_URI            = data.terraform_remote_state.keycloak.outputs.keycloak_api_url
    OIDC_LOGOUT_URI              = data.terraform_remote_state.keycloak.outputs.keycloak_logout_url
    OIDC_USERNAME_CLAIM          = "preferred_username"
    OIDC_DISPLAY_NAME            = "Keycloak"
    OIDC_SCOPES                  = "openid"
    FORCE_HTTPS                  = "false" # handled by Traefik
    TELEMETRY                    = "false"
    ENABLE_UPDATES               = "false" # this is actually a telemetry flag...
    WEB_CONCURRENCY              = 1       # memory in M / 512 (ish)
    DEBUG                        = ""
    LOG_LEVEL                    = "info"
    SMTP_HOST                    = var.smtp_host
    SMTP_PORT                    = var.smtp_port
    SMTP_USERNAME                = var.smtp_username
    SMTP_FROM_EMAIL              = "Outline <noreply@${var.server_base_domain}>"
    SMTP_REPLY_EMAIL             = ""
    SMTP_TLS_CIPHERS             = ""
    SMTP_SECURE                  = "true"
    DEFAULT_LANGUAGE             = "en_US"
    RATE_LIMITER_ENABLED         = "true"
    RATE_LIMITER_REQUESTS        = 1000
    RATE_LIMITER_DURATION_WINDOW = 60
    # Must use the redis:// scheme: Valkey speaks the Redis wire protocol, and
    # Outline >= 1.12's ioredis no longer accepts the valkey:// scheme (it
    # misparses it as a unix socket path -> connect ENOENT //valkey:6379).
    REDIS_URL  = module.valkey.url
    SENTRY_DSN = local.sentry_dsn
  }
}

resource "kubernetes_secret_v1" "outline_env" {
  metadata {
    name      = "outline-env"
    namespace = kubernetes_namespace_v1.outline.metadata[0].name
  }

  data = {
    SECRET_KEY            = random_id.outline_secret_key.hex
    UTILS_SECRET          = random_id.outline_utils_secret.hex
    DATABASE_URL          = "postgresql://${module.db.username}:${module.db.password}@${module.db.host}:5432/${module.db.database}"
    AWS_SECRET_ACCESS_KEY = module.rustfs.secret_key
    OIDC_CLIENT_SECRET    = random_password.keycloak_client_secret.result
    SMTP_PASSWORD         = var.smtp_password
  }
}

resource "kubernetes_deployment_v1" "outline" {
  metadata {
    name      = "outline"
    namespace = kubernetes_namespace_v1.outline.metadata[0].name
  }

  # Instrumentation CR must exist before a pod is admitted, else the
  # opentelemetry-operator injection webhook has nothing to inject
  # (cold-apply race — see iac/web-check/web-check.tf).
  depends_on = [kubernetes_manifest.outline_instrumentation]

  spec {
    replicas = 1

    selector {
      match_labels = {
        app = "outline"
      }
    }

    template {
      metadata {
        labels = {
          app = "outline"
        }

        # Pod-level (NOT namespace-level) injection annotation. The outline
        # namespace also runs rustfs (a Rust binary); a namespace-level
        # inject-nodejs would make the operator try to inject the Node SDK
        # into rustfs and break it. Keep this on the pod template only.
        annotations = {
          # Rolls the pod when its config changes: the new pod has to be ready
          # before the old one goes (replace_triggered_by deleted it first).
          "checksum/config"                                = nonsensitive(sha256(jsonencode([kubernetes_config_map_v1.outline_env.data, kubernetes_secret_v1.outline_env.data])))
          "instrumentation.opentelemetry.io/inject-nodejs" = "true"
        }
      }

      spec {
        container {
          # Bundles Node 26.15.1 (1.12.0 and up have the CVE-2026-111497 / Node2Shell fix).
          image = "outlinewiki/outline:1.14.1"
          name  = "outline"

          env_from {
            config_map_ref {
              name = kubernetes_config_map_v1.outline_env.metadata[0].name
            }
          }

          env_from {
            secret_ref {
              name = kubernetes_secret_v1.outline_env.metadata[0].name
            }
          }

          # Holds the other two probes off until the app is up (max 120s).
          startup_probe {
            http_get {
              path = "/_health"
              port = 3000
            }

            period_seconds    = 2
            timeout_seconds   = 2
            failure_threshold = 60
          }

          readiness_probe {
            http_get {
              path = "/_health"
              port = 3000
            }

            period_seconds    = 5
            timeout_seconds   = 3
            failure_threshold = 3
          }

          # Only checks the port: /_health fails when the database or Valkey is
          # away, and restarting Outline wouldn't fix that.
          liveness_probe {
            tcp_socket {
              port = 3000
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
              cpu    = "30m"
              memory = "384Mi"
            }

            limits = {
              cpu    = "600m"
              memory = "768Mi"
            }
          }
        }
      }
    }
  }
}

module "outline_ingress" {
  source = "../modules/ingress"

  name      = "outline"
  namespace = kubernetes_namespace_v1.outline.metadata[0].name
  domain    = local.outline_domain

  target_port = kubernetes_config_map_v1.outline_env.data.PORT

  selector = {
    app = "outline"
  }

  homepage = {
    name        = "Outline"
    group       = "Apps"
    description = "Wiki and notes"
    icon        = "outline.png"
  }
}
