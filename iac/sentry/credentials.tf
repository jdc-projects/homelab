resource "random_password" "sentry_admin_password" {
  length  = 32
  special = false
}

# RustFS credentials for the Sentry chart's filestore.s3.existingSecret (these
# keys are the chart's defaults).
resource "kubernetes_secret_v1" "sentry_rustfs" {
  metadata {
    name      = "sentry-rustfs"
    namespace = local.ns
  }

  data = {
    s3-access-key-id     = module.rustfs.access_key
    s3-secret-access-key = module.rustfs.secret_key
  }
}

# Shared application secret bag. Consumed by:
#  - user.existingSecret           (admin-password)  -> db-init createuser
#  - mail.existingSecret           (mail-password)
#  - sentry.web.existingSecretEnv  (OIDC_CLIENT_SECRET) -> sentry.conf.py OIDC plugin
resource "kubernetes_secret_v1" "sentry_secrets" {
  metadata {
    name      = "sentry-secrets"
    namespace = local.ns
  }

  data = {
    admin-password     = random_password.sentry_admin_password.result
    mail-password      = var.smtp_password
    OIDC_CLIENT_SECRET = random_password.sentry_oidc_client_secret.result
  }
}
