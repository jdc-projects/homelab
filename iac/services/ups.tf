resource "kubernetes_namespace_v1" "ups" {
  metadata {
    name = "ups"
  }
}

module "ups_ingress" {
  source = "../modules/ingress"

  name        = "ups"
  namespace   = kubernetes_namespace_v1.ups.metadata[0].name
  domain      = "ups.${var.server_base_domain}"
  target_port = 443

  external_name = "192.168.100.160"

  is_scheme_http = false

  auth_mode           = "oidc-interactive"
  keycloak_auth_realm = "master"

  homepage = {
    name        = "UPS"
    group       = "Hardware"
    description = "Power"
    icon        = "mdi-power-plug-battery-outline"
  }
}
