# Basic auth mode (auth_mode = "basic-auth"): Traefik's native basicAuth middleware challenges the
# client for a username/password (browser prompt, curl -u, ...). Plain HTTP Basic: every request
# re-verifies a bcrypt hash (cost 10 = tens of ms of edge CPU) and there is no session, SSO or
# lockout - suited to low-traffic routes and non-browser clients that cannot do OIDC.
#
# Credentials come from auth_basic_users (username => plaintext). They are bcrypt-hashed here at
# apply time; only the hashes reach the cluster (a Secret in the app namespace, read by the
# middleware via basicAuth.secret - the v3 CRD has no inline users/usersFile). Nothing derived
# from the plaintext except the hashes (and the sha256 change-trigger fingerprint) is stored in
# state, so the plaintext itself lives only where the caller defines it (tfvars, -var, ...).
#
# The Authorization header is stripped before forwarding (auth_basic_remove_header, default true) so
# backends with their own auth do not see the Basic credential as a login attempt. To share one
# credential set / browser prompt across routes on the same host, reference this module's
# auth_basic_middleware_* outputs from the other routes' extra_middlewares (same pattern as the
# OIDC interactive middleware).

resource "terraform_data" "auth_basic_users" {
  count = var.auth_mode == "basic-auth" ? 1 : 0

  # bcrypt() salts randomly, so evaluating it directly in the Secret below would be a spurious
  # diff on every plan (and a rewrite on every apply). The hash list is frozen here instead:
  # ignore_changes keeps the stored value, and triggers_replace regenerates it only when the
  # users change. The trigger is a sha256 fingerprint so the plaintext is not duplicated in state.
  triggers_replace = { users = sha256(jsonencode(var.auth_basic_users)) }
  input            = join("\n", [for username, password in var.auth_basic_users : "${username}:${bcrypt(password, 10)}"])

  lifecycle {
    ignore_changes = [input]
  }
}

resource "kubernetes_secret_v1" "auth_basic" {
  count = var.auth_mode == "basic-auth" ? 1 : 0

  metadata {
    name      = "${var.name}-basic-auth"
    namespace = var.namespace
  }

  # htpasswd format under the key Traefik expects: one "user:bcrypt-hash" per line.
  data = {
    users = terraform_data.auth_basic_users[0].output
  }
}

resource "kubernetes_manifest" "basic_auth_middleware" {
  count = var.auth_mode == "basic-auth" ? 1 : 0

  manifest = {
    apiVersion = "traefik.io/v1alpha1"
    kind       = "Middleware"

    metadata = {
      name      = "${var.name}-auth-basic"
      namespace = var.namespace
    }

    spec = {
      # headerField is omitted (not sent empty) when unset, mirroring the OIDC middlewares.
      basicAuth = merge(
        {
          secret       = kubernetes_secret_v1.auth_basic[0].metadata[0].name
          realm        = var.auth_basic_realm
          removeHeader = var.auth_basic_remove_header
        },
        var.auth_basic_header_field != "" ? { headerField = var.auth_basic_header_field } : {},
      )
    }
  }
}
