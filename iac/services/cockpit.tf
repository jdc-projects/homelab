resource "kubernetes_namespace_v1" "cockpit" {
  metadata {
    name = "cockpit"
  }
}

# user encounters error when trying to login to cockpit, but keeping the ingress so I can fix it later
module "cockpit_ingress" {
  source = "../modules/ingress"

  name        = "cockpit"
  namespace   = kubernetes_namespace_v1.cockpit.metadata[0].name
  domain      = "cockpit.${var.server_base_domain}"
  target_port = 9090

  external_name = "192.168.100.190"

  is_scheme_http = false

  auth_mode           = "oidc-interactive"
  keycloak_auth_realm = "master"

  homepage = {
    name        = "Cockpit"
    group       = "Hardware"
    description = "Host management"
    icon        = "cockpit.png"
  }
}
