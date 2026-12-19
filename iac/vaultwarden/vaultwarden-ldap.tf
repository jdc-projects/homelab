resource "kubernetes_config_map_v1" "vaultwarden_ldap_env" {
  metadata {
    name      = "vaultwarden-ldap"
    namespace = kubernetes_namespace_v1.vaultwarden.metadata[0].name
  }

  data = {
    # In-cluster service, NOT the public URL: the vaultwarden-admin ingress
    # puts interactive OIDC in front of /admin, which this sync (admin-token
    # auth only) can never complete — through the ingress it 401s forever.
    # The internal service bypasses Traefik entirely; ADMIN_TOKEN still
    # authenticates to vaultwarden itself.
    APP_VAULTWARDEN_URL            = "http://vaultwarden-internal.${kubernetes_namespace_v1.vaultwarden.metadata[0].name}.svc.cluster.local"
    APP_LDAP_HOST                  = "idm.${var.server_base_domain}"
    APP_LDAP_SSL                   = "true"
    APP_LDAP_BIND_DN               = "uid=${data.terraform_remote_state.openldap.outputs.admin_username},ou=people,dc=idm,dc=homelab"
    APP_LDAP_SEARCH_BASE_DN        = "dc=idm,dc=homelab"
    APP_LDAP_SEARCH_FILTER         = "(&(objectClass=inetOrgPerson)(|(memberOf=cn=app_users,ou=groups,dc=idm,dc=homelab)(memberOf=cn=app_admins,ou=groups,dc=idm,dc=homelab)))"
    APP_LDAP_SYNC_INTERVAL_SECONDS = "60"
  }
}

resource "kubernetes_secret_v1" "vaultwarden_ldap_env" {
  metadata {
    name      = "vaultwarden-ldap"
    namespace = kubernetes_namespace_v1.vaultwarden.metadata[0].name
  }

  data = {
    APP_VAULTWARDEN_ADMIN_TOKEN = random_password.vaultwarden_admin_token.result
    APP_LDAP_BIND_PASSWORD      = data.terraform_remote_state.openldap.outputs.admin_password
  }
}

resource "kubernetes_deployment_v1" "vaultwarden_ldap_deployment" {
  metadata {
    name      = "vaultwarden-ldap"
    namespace = kubernetes_namespace_v1.vaultwarden.metadata[0].name
  }

  spec {
    replicas = 1

    selector {
      match_labels = {
        app = "vaultwarden-ldap"
      }
    }

    template {
      metadata {
        labels = {
          app = "vaultwarden-ldap"
        }

        # Rolls the pod when its config changes: the new pod has to be ready
        # before the old one goes (replace_triggered_by deleted it first).
        annotations = {
          "checksum/config" = nonsensitive(sha256(jsonencode([kubernetes_config_map_v1.vaultwarden_ldap_env.data, kubernetes_secret_v1.vaultwarden_ldap_env.data])))
        }
      }

      spec {
        container {
          # No probes: a sync loop with no endpoint; it exits (and restarts) on failure.
          image = "vividboarder/vaultwarden_ldap:2.2.1"
          name  = "vaultwarden-ldap"

          env_from {
            config_map_ref {
              name = kubernetes_config_map_v1.vaultwarden_ldap_env.metadata[0].name
            }
          }

          env_from {
            secret_ref {
              name = kubernetes_secret_v1.vaultwarden_ldap_env.metadata[0].name
            }
          }

          resources {
            requests = {
              cpu    = "15m"
              memory = "16Mi"
            }

            limits = {
              cpu    = "1500m"
              memory = "128Mi"
            }
          }
        }
      }
    }
  }


  depends_on = [kubernetes_deployment_v1.vaultwarden_deployment]
}
