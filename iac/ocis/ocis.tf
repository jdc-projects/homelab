# The owncloud/ocis-charts repo does not publish versioned releases, so the
# chart is fetched at a commit on `main`, bumped deliberately. This pin is
# chart 0.8.0 (appVersion 8.2.4): the 8.x app baseline, the storage-users
# clean-expired-uploads CronJob NATS fix, and optional (off by default)
# MFA/Vault chart support. Note the 0.7 -> 0.8 jump also upgrades the ocis
# app itself 7.1.4 -> 8.2.0. Get the latest SHA from:
# https://github.com/owncloud/ocis-charts/commits/main/
#
# A data source, so the chart is on disk at plan time on a fresh checkout. (A
# null_resource that re-cloned on every apply used to force the whole release
# to be uninstalled and reinstalled each time.)
data "external" "ocis_chart" {
  program = ["${path.module}/fetch-chart.sh"]

  query = {
    commit_sha = "d9fd9ac62ef4532a4b8ac8012389a1b41c1b1cf9"
  }
}

locals {
  ocis_domain = "files.${var.server_base_domain}"
}

resource "helm_release" "ocis" {
  name  = "ocis"
  chart = data.external.ocis_chart.result.path

  namespace = kubernetes_namespace_v1.ocis.metadata[0].name

  timeout = 600

  set = [
    {
      name  = "logging.level"
      value = "info"
    },
    {
      name  = "logging.color"
      value = "false"
    },
    {
      name  = "logging.pretty"
      value = "false"
    },

    {
      name  = "externalDomain"
      value = local.ocis_domain
    },

    {
      name  = "cache.type"
      value = "noop"
    },

    {
      name  = "features.emailNotifications.enabled"
      value = "true"
    },
    {
      name  = "features.emailNotifications.smtp.host"
      value = var.smtp_host
    },
    {
      name  = "features.emailNotifications.smtp.port"
      value = var.smtp_port
    },
    {
      name  = "features.emailNotifications.smtp.sender"
      value = "noreply@${var.server_base_domain}"
    },
    {
      name  = "features.emailNotifications.smtp.authentication"
      value = "login"
    },
    {
      name  = "features.emailNotifications.smtp.encryption"
      value = "tls"
    },

    {
      name  = "features.sharing.publiclink.writeableShareMustHavePassword"
      value = "true"
    },

    {
      name  = "features.externalUserManagement.enabled"
      value = "true"
    },
    {
      name  = "features.externalUserManagement.oidc.issuerURI"
      value = data.terraform_remote_state.keycloak.outputs.keycloak_issuer_url
    },
    {
      name  = "features.externalUserManagement.oidc.sessionManagementLink"
      value = "${data.terraform_remote_state.keycloak.outputs.keycloak_issuer_url}/account/"
    },
    {
      name  = "features.externalUserManagement.oidc.editAccountLink"
      value = "${data.terraform_remote_state.keycloak.outputs.keycloak_issuer_url}/account/"
    },
    {
      name  = "features.externalUserManagement.oidc.userIDClaim"
      value = "preferred_username"
    },
    {
      name  = "features.externalUserManagement.oidc.userIDClaimAttributeMapping"
      value = "userid"
    },
    {
      name  = "features.externalUserManagement.oidc.accessTokenVerifyMethod"
      value = "jwt"
    },
    {
      # Validate tokens locally (JWKS) and read claims - including the `roles`
      # role-assignment claim, which the Keycloak mapper adds to the access
      # token (see keycloak-roles.tf) - without a per-request call to
      # Keycloak's userinfo endpoint. That call left the cluster via the
      # public URL (pod -> Cloudflare -> Traefik -> crowdsec bouncer ->
      # Keycloak), making OCIS auth hostage to edge health: when appsec
      # fail-closed during file uploads (2026-10-29), every authenticated
      # OCIS request 401'd. Trade-off: role changes apply at the next token
      # refresh instead of the next request.
      name  = "features.externalUserManagement.oidc.skipUserInfo"
      value = "true"
    },
    {
      name  = "features.externalUserManagement.oidc.roleAssignment.enabled"
      value = "true"
    },
    {
      name  = "features.externalUserManagement.oidc.roleAssignment.claim"
      value = "roles"
    },

    {
      name  = "features.externalUserManagement.ldap.writeable"
      value = "false"
    },
    {
      name  = "features.externalUserManagement.ldap.uri"
      value = "ldaps://idm.${var.server_base_domain}"
    },
    {
      name  = "features.externalUserManagement.ldap.bindDN"
      value = "uid=${data.terraform_remote_state.openldap.outputs.admin_username}\\,ou=people\\,dc=idm\\,dc=homelab"
    },
    {
      name  = "features.externalUserManagement.ldap.useServerUUID"
      value = "true"
    },
    {
      name  = "features.externalUserManagement.ldap.user.schema.id"
      value = "uid"
    },
    {
      name  = "features.externalUserManagement.ldap.user.baseDN"
      value = "ou=people\\,dc=idm\\,dc=homelab"
    },
    {
      name  = "features.externalUserManagement.ldap.group.schema.id"
      value = "cn"
    },
    {
      name  = "features.externalUserManagement.ldap.group.schema.member"
      value = "member"
    },
    {
      name  = "features.externalUserManagement.ldap.group.baseDN"
      value = "ou=groups\\,dc=idm\\,dc=homelab"
    },
    {
      name  = "features.externalUserManagement.ldap.group.objectClass"
      value = "groupOfNames"
    },
    {
      name  = "features.externalUserManagement.ldap.disableUsers.disableMechanism"
      value = "group"
    },
    {
      name  = "features.externalUserManagement.ldap.disableUsers.disabledUsersGroupDN"
      value = "cn=app_disabled\\,ou=groups\\,dc=idm\\,dc=homelab"
    },

    {
      name  = "ingress.enabled"
      value = "false"
    },

    {
      name  = "configRefs.storageusersConfigRef"
      value = kubernetes_config_map_v1.storage_users.metadata[0].name
    },
    {
      name  = "configRefs.graphConfigRef"
      value = kubernetes_config_map_v1.graph.metadata[0].name
    },

    {
      name  = "secretRefs.jwtSecretRef"
      value = kubernetes_secret_v1.jwt_secret.metadata[0].name
    },
    {
      name  = "secretRefs.ldapSecretRef"
      value = kubernetes_secret_v1.ldap_bind_secrets.metadata[0].name
    },
    {
      name  = "secretRefs.machineAuthApiKeySecretRef"
      value = kubernetes_secret_v1.machine_auth_api_key.metadata[0].name
    },
    {
      name  = "secretRefs.notificationsSmtpSecretRef"
      value = kubernetes_secret_v1.notifications_smtp_secret.metadata[0].name
    },
    {
      name  = "secretRefs.storagesystemJwtSecretRef"
      value = kubernetes_secret_v1.storage_system_jwt_secret.metadata[0].name
    },
    {
      name  = "secretRefs.storagesystemSecretRef"
      value = kubernetes_secret_v1.storage_system.metadata[0].name
    },
    {
      name  = "secretRefs.thumbnailsSecretRef"
      value = kubernetes_secret_v1.thumbnails_transfer_secret.metadata[0].name
    },
    {
      name  = "secretRefs.transferSecretSecretRef"
      value = kubernetes_secret_v1.transfer_secret.metadata[0].name
    },

    {
      name  = "services.nats.persistence.enabled"
      value = "true"
    },
    {
      name  = "services.nats.persistence.existingClaim"
      value = kubernetes_persistent_volume_claim_v1.ocis["nats"].metadata[0].name
    },

    {
      name  = "services.search.persistence.enabled"
      value = "true"
    },
    {
      name  = "services.search.persistence.existingClaim"
      value = kubernetes_persistent_volume_claim_v1.ocis["search"].metadata[0].name
    },

    {
      name  = "services.storagesystem.persistence.enabled"
      value = "true"
    },
    {
      name  = "services.storagesystem.persistence.chownInitContainer"
      value = "true"
    },
    {
      name  = "services.storagesystem.persistence.existingClaim"
      value = kubernetes_persistent_volume_claim_v1.ocis["storagesystem"].metadata[0].name
    },

    {
      name  = "services.storageusers.persistence.enabled"
      value = "true"
    },
    {
      name  = "services.storageusers.persistence.chownInitContainer"
      value = "true"
    },
    {
      name  = "services.storageusers.persistence.existingClaim"
      value = kubernetes_persistent_volume_claim_v1.ocis["storageusers"].metadata[0].name
    },

    {
      name  = "services.thumbnails.persistence.enabled"
      value = "true"
    },
    {
      name  = "services.thumbnails.persistence.chownInitContainer"
      value = "true"
    },
    {
      name  = "services.thumbnails.persistence.existingClaim"
      value = kubernetes_persistent_volume_claim_v1.ocis["thumbnails"].metadata[0].name
    },

    {
      name  = "services.web.config.oidc.webClientID"
      value = keycloak_openid_client.ocis_web.client_id
    },
    {
      name  = "services.web.persistence.enabled"
      value = "true"
    },
    {
      name  = "services.web.persistence.chownInitContainer"
      value = "true"
    },
    {
      name  = "services.web.persistence.existingClaim"
      value = kubernetes_persistent_volume_claim_v1.ocis["web"].metadata[0].name
    },
  ]

  # Adds the readiness probes the chart has no values for.
  postrender = {
    binary_path = "${path.module}/postrender.sh"
    # Ignored by the script: the provider only compares this block, so without
    # the hash an edit to the script would never be rolled out.
    args = [filesha256("${path.module}/postrender.sh")]
  }

  # Requests ~ 7-day p95, limits ~ 1.5x the 30-day peak.
  values = [
    yamlencode({
      # Default for every service; most idle at ~10m / ~60Mi.
      resources = {
        requests = { cpu = "10m", memory = "64Mi" }
        limits   = { cpu = "200m", memory = "128Mi" }
      }
      # The CronJobs (cleanups, notification digests).
      jobResources = {
        requests = { cpu = "10m", memory = "32Mi" }
        limits   = { cpu = "500m", memory = "256Mi" }
      }
      services = {
        # Services that touch file content (uploads, WebDAV, thumbnails,
        # indexing, post-processing) get 1 CPU / 512Mi limits: the 30-day
        # data barely covers real file work, and a small limit would OOM or
        # stall an upload.
        nats = {
          resources = {
            requests = { cpu = "30m", memory = "128Mi" }
            limits   = { cpu = "200m", memory = "256Mi" }
          }
        }
        web = {
          resources = {
            requests = { cpu = "10m", memory = "96Mi" }
            limits   = { cpu = "200m", memory = "192Mi" }
          }
        }
        storageusers = {
          resources = {
            requests = { cpu = "10m", memory = "64Mi" }
            limits   = { cpu = "1", memory = "512Mi" }
          }
        }
        ocdav = {
          resources = {
            requests = { cpu = "10m", memory = "64Mi" }
            limits   = { cpu = "1", memory = "512Mi" }
          }
        }
        webdav = {
          resources = {
            requests = { cpu = "10m", memory = "64Mi" }
            limits   = { cpu = "1", memory = "512Mi" }
          }
        }
        frontend = {
          resources = {
            requests = { cpu = "10m", memory = "64Mi" }
            limits   = { cpu = "1", memory = "512Mi" }
          }
        }
        thumbnails = {
          resources = {
            requests = { cpu = "10m", memory = "64Mi" }
            limits   = { cpu = "1", memory = "512Mi" }
          }
        }
        search = {
          resources = {
            requests = { cpu = "10m", memory = "64Mi" }
            limits   = { cpu = "1", memory = "512Mi" }
          }
        }
        postprocessing = {
          resources = {
            requests = { cpu = "10m", memory = "64Mi" }
            limits   = { cpu = "1", memory = "512Mi" }
          }
        }
        proxy = {
          resources = {
            requests = { cpu = "15m", memory = "96Mi" }
            limits   = { cpu = "1", memory = "512Mi" }
          }
        }
      }
    }),
  ]
}

module "ocis_ingress" {
  source = "../modules/ingress"

  name      = "ocis"
  namespace = kubernetes_namespace_v1.ocis.metadata[0].name
  domain    = local.ocis_domain

  target_port = 9200

  existing_service_name      = "proxy"
  existing_service_namespace = helm_release.ocis.namespace

  homepage = {
    name        = "ownCloud"
    group       = "Apps"
    description = "Files and sharing"
    icon        = "owncloud.png"
  }
}
