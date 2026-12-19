locals {
  n8n_domain = "n8n.${var.server_base_domain}"
}

resource "kubernetes_config_map" "n8n_env" {
  metadata {
    name      = "n8n-env"
    namespace = kubernetes_namespace.n8n.metadata[0].name
  }

  data = {
    N8N_HOST                          = local.n8n_domain
    N8N_PORT                          = 5678
    N8N_PROTOCOL                      = "https"
    WEBHOOK_URL                       = "https://${local.n8n_domain}"
    GENERIC_TIMEZONE                  = "UTC"
    NODE_ENV                          = "production"
    N8N_METRICS                       = "true"
    N8N_DIAGNOSTICS_ENABLED           = "false"
    N8N_PERSONALIZATION_ENABLED       = "false"
    N8N_VERSION_NOTIFICATIONS_ENABLED = "false"
    N8N_TEMPLATES_ENABLED             = "true"
    QUEUE_BULL_REDIS_HOST             = helm_release.valkey.name
    QUEUE_BULL_REDIS_PORT             = "6379"
    QUEUE_BULL_REDIS_DB               = "0"
    N8N_ADDITIONAL_NON_UI_ROUTES      = "auth"
    EXTERNAL_HOOK_FILES               = "/hooks/hooks.js"
    EXTERNAL_FRONTEND_HOOKS_URLS      = "/assets/oidc-frontend-hook.js"
    OIDC_ISSUER_URL                   = data.terraform_remote_state.keycloak.outputs.keycloak_issuer_url
    OIDC_CLIENT_ID                    = keycloak_openid_client.n8n.client_id
    OIDC_REDIRECT_URI                 = "https://${local.n8n_domain}/auth/oidc/callback"
    # n8n 3.0 lowers these three defaults. Set them to the 2.x values so the move to 3.x
    # changes nothing but the image.
    N8N_RUNNERS_TASK_TIMEOUT                         = "300"
    N8N_COMPRESSION_NODE_MAX_DECOMPRESSED_SIZE_BYTES = "2147483648"
    N8N_COMPRESSION_NODE_MAX_ZIP_ENTRIES             = "5000"
    # n8n 3.0 enforces a nonce-based Content-Security-Policy. Cloudflare proxies this hostname
    # with Rocket Loader on, and its bootstrap script carries no nonce, so the browser blocks it;
    # n8n's own scripts, which Rocket Loader is then meant to start, never run: a blank page.
    # {} disables the policy, which is how 2.x behaved (it only reported). Remove this once
    # Rocket Loader is off for this hostname.
    N8N_CONTENT_SECURITY_POLICY = "{}"
  }
}

resource "kubernetes_secret" "n8n_env" {
  metadata {
    name      = "n8n-env"
    namespace = kubernetes_namespace.n8n.metadata[0].name
  }

  data = {
    N8N_ENCRYPTION_KEY     = random_password.n8n_encryption_key.result
    DB_TYPE                = "postgresdb"
    DB_POSTGRESDB_HOST     = "${kubernetes_manifest.n8n_db.manifest.metadata.name}-rw"
    DB_POSTGRESDB_PORT     = "5432"
    DB_POSTGRESDB_DATABASE = kubernetes_manifest.n8n_db.manifest.spec.bootstrap.initdb.database
    DB_POSTGRESDB_USER     = random_password.n8n_db_username.result
    DB_POSTGRESDB_PASSWORD = random_password.n8n_db_password.result
    OIDC_CLIENT_SECRET     = random_password.keycloak_client_secret.result
  }
}

resource "kubernetes_config_map" "n8n_hooks" {
  metadata {
    name      = "n8n-hooks"
    namespace = kubernetes_namespace.n8n.metadata[0].name
  }

  data = {
    "hooks.js" = file("${path.module}/hooks.js")
  }
}

resource "kubernetes_deployment" "n8n" {
  metadata {
    name      = "n8n"
    namespace = kubernetes_namespace.n8n.metadata[0].name
  }

  # Instrumentation CR must exist before a pod is admitted, else the operator's
  # injection webhook has nothing to inject (cold-apply race).
  depends_on = [kubernetes_manifest.n8n_instrumentation]

  spec {
    replicas = 1

    selector {
      match_labels = {
        app = "n8n"
      }
    }

    template {
      metadata {
        labels = {
          app = "n8n"
        }

        annotations = {
          # Rolls the pod when its config changes: the new pod has to be ready
          # before the old one goes (replace_triggered_by deleted it first).
          "checksum/config"                                = nonsensitive(sha256(jsonencode([kubernetes_config_map.n8n_env.data, kubernetes_config_map.n8n_hooks.data, kubernetes_secret.n8n_env.data])))
          "instrumentation.opentelemetry.io/inject-nodejs" = "true"
        }
      }

      spec {
        init_container {
          image = "alpine:3.24.1"
          name  = "n8n-chown"

          resources {
            requests = {
              cpu    = "10m"
              memory = "32Mi"
            }

            limits = {
              cpu    = "500m"
              memory = "256Mi"
            }
          }

          command = ["sh", "-c", "chown -R 1000:1000 /home/node/.n8n"]

          security_context {
            run_as_user = 0
          }

          volume_mount {
            mount_path = "/home/node/.n8n"
            name       = "n8n-data"
          }
        }

        container {
          # 3.5.5 (n8n 3.x, stable since 3.4.1 on 26 Nov 2026) leaves one critical CVE in the
          # image, the mongodb driver one (CVE-2026-126837) that no n8n release has fixed;
          # 2.44.7 had seven. Starting on 3.x needs the HooksService-based hooks.js: n8n 2.50+
          # moved the module the old hook loaded, and a failing n8n.ready hook stops n8n starting.
          image = "n8nio/n8n:3.5.5"
          name  = "n8n"

          env_from {
            config_map_ref {
              name = kubernetes_config_map.n8n_env.metadata[0].name
            }
          }

          env_from {
            secret_ref {
              name = kubernetes_secret.n8n_env.metadata[0].name
            }
          }

          port {
            container_port = 5678
            name           = "http"
          }

          volume_mount {
            name       = "n8n-data"
            mount_path = "/home/node/.n8n"
          }

          volume_mount {
            name       = "n8n-hooks"
            mount_path = "/hooks"
            read_only  = true
          }

          # Holds the other two probes off until the app is up (max 300s).
          startup_probe {
            http_get {
              path = "/"
              port = 5678
            }

            period_seconds    = 2
            timeout_seconds   = 2
            failure_threshold = 150
          }

          # /healthz is a shallow process check that keeps returning 200 while the
          # postgres pool is poisoned, so a wedged instance never restarts.
          # /healthz/readiness fails when the db is unreachable, letting kubelet
          # recycle the pod (e.g. after a cnpg switchover or during the nightly
          # velero hibernation window).
          liveness_probe {
            http_get {
              path = "/healthz/readiness"
              port = 5678
            }

            period_seconds    = 10
            timeout_seconds   = 5
            failure_threshold = 6
          }

          readiness_probe {
            http_get {
              path = "/"
              port = 5678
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
              cpu    = "60m"
              memory = "768Mi"
            }

            limits = {
              cpu    = "2"
              memory = "1536Mi"
            }
          }
        }

        volume {
          name = "n8n-data"
          persistent_volume_claim {
            claim_name = kubernetes_persistent_volume_claim.n8n_data.metadata[0].name
          }
        }

        volume {
          name = "n8n-hooks"
          config_map {
            name = kubernetes_config_map.n8n_hooks.metadata[0].name
          }
        }
      }
    }
  }
}

module "n8n_ingress" {
  source = "../modules/ingress"

  name      = "n8n"
  namespace = kubernetes_namespace.n8n.metadata[0].name
  domain    = local.n8n_domain

  target_port = 5678

  selector = {
    app = "n8n"
  }
}
