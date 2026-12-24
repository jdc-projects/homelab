resource "kubernetes_config_map_v1" "ldap_user_manager_env" {
  metadata {
    name      = "ldap-user-manager-env"
    namespace = kubernetes_namespace_v1.openldap.metadata[0].name
  }

  data = {
    LDAP_URI                           = "ldaps://idm.${var.server_base_domain}"
    LDAP_BASE_DN                       = "dc=idm,dc=homelab"
    LDAP_ADMIN_BIND_DN                 = "cn=${random_password.openldap_admin_username.result},dc=idm,dc=homelab"
    LDAP_ADMINS_GROUP                  = "system_admins"
    SERVER_HOSTNAME                    = "idm.${var.server_base_domain}"
    SERVER_PORT                        = "80"
    NO_HTTPS                           = "TRUE"
    ORGANISATION_NAME                  = var.server_base_domain
    SITE_NAME                          = "${var.server_base_domain} Account Management"
    LDAP_REQUIRE_STARTTLS              = "FALSE"
    FORCE_RFC2307BIS                   = "TRUE"
    DEFAULT_USER_GROUP                 = "app_guests"
    USERNAME_FORMAT                    = "{first_name}.{last_name}"
    SMTP_HOSTNAME                      = var.smtp_host
    SMTP_HOST_PORT                     = var.smtp_port
    SMTP_USERNAME                      = var.smtp_username
    SMTP_USE_TLS                       = "TRUE"
    EMAIL_FROM_ADDRESS                 = "noreply@${var.server_base_domain}"
    EMAIL_FROM_NAME                    = "LDAP User Manager ${var.server_base_domain}"
    LDAP_GROUP_MEMBERSHIP_ATTRIBUTE    = "member"
    LDAP_ACCOUNT_ADDITIONAL_ATTRIBUTES = "displayName:Display Name"
  }
}

resource "kubernetes_secret_v1" "ldap_user_manager_env" {
  metadata {
    name      = "ldap-user-manager-env"
    namespace = kubernetes_namespace_v1.openldap.metadata[0].name
  }

  data = {
    LDAP_ADMIN_BIND_PWD = random_password.openldap_admin_password.result
    SMTP_PASSWORD       = var.smtp_password
  }
}

resource "kubernetes_deployment_v1" "ldap_user_manager" {
  metadata {
    name      = "ldap-user-manager"
    namespace = kubernetes_namespace_v1.openldap.metadata[0].name
  }

  spec {
    replicas = 1

    selector {
      match_labels = {
        app = "ldap-user-manager"
      }
    }

    template {
      metadata {
        labels = {
          app = "ldap-user-manager"
        }

        # Rolls the pod when its config changes: the new pod has to be ready
        # before the old one goes (replace_triggered_by deleted it first).
        annotations = {
          "checksum/config" = nonsensitive(sha256(jsonencode([kubernetes_config_map_v1.ldap_user_manager_env.data, kubernetes_secret_v1.ldap_user_manager_env.data])))
        }
      }

      spec {
        container {
          image = "wheelybird/luminary:v2.3.3"
          name  = "ldap-user-manager"

          env_from {
            config_map_ref {
              name = kubernetes_config_map_v1.ldap_user_manager_env.metadata[0].name
            }
          }

          env_from {
            secret_ref {
              name = kubernetes_secret_v1.ldap_user_manager_env.metadata[0].name
            }
          }

          # Holds the other two probes off until the app is up (max 60s).
          startup_probe {
            http_get {
              path = "/"
              port = 80
            }

            period_seconds    = 2
            timeout_seconds   = 2
            failure_threshold = 30
          }

          readiness_probe {
            http_get {
              path = "/"
              port = 80
            }

            period_seconds    = 5
            timeout_seconds   = 3
            failure_threshold = 3
          }

          liveness_probe {
            http_get {
              path = "/"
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
              memory = "64Mi"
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

module "ldap_user_manager_ingress" {
  source = "../modules/ingress"

  name      = "ldap-user-manager"
  namespace = kubernetes_namespace_v1.openldap.metadata[0].name
  domain    = "idm.${var.server_base_domain}"

  target_port = kubernetes_config_map_v1.ldap_user_manager_env.data.SERVER_PORT

  selector = {
    app = "ldap-user-manager"
  }

  homepage = {
    name        = "LDAP users"
    group       = "Infrastructure"
    description = "Users and groups"
    icon        = "mdi-account-group"
  }
}
