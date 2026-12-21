locals {
  traefik_dashboard_domain = "traefik.${var.server_base_domain}"
  traefik_dashboard_port   = 9000
}

resource "kubernetes_namespace_v1" "traefik_dashboard" {
  metadata {
    name = "traefik-dashboard"
  }
}

module "traefik_dashboard_ingress" {
  source = "../modules/ingress"

  name        = "traefik-dashboard"
  namespace   = kubernetes_namespace_v1.traefik_dashboard.metadata[0].name
  domain      = local.traefik_dashboard_domain
  target_port = local.traefik_dashboard_port

  existing_service_name      = "traefik-dashboard" # iac/traefik/traefik.tf
  existing_service_namespace = "traefik"

  priority = 900

  auth_mode           = "oidc-interactive"
  keycloak_auth_realm = "master"

  extra_middlewares = [{
    name      = kubernetes_manifest.traefik_dashboard_add_prefix_middleware.manifest.metadata.name
    namespace = kubernetes_manifest.traefik_dashboard_add_prefix_middleware.manifest.metadata.namespace
  }]

  homepage = {
    name         = "Traefik"
    group        = "Infrastructure"
    description  = "Reverse proxy"
    icon         = "traefik.png"
    site_monitor = "http://traefik-dashboard.traefik.svc:${local.traefik_dashboard_port}/ping" # pods are in traefik

    widget = {
      type = "traefik"
      url  = "http://traefik-dashboard.traefik.svc:${local.traefik_dashboard_port}"
    }
  }
}

# api and ping reuse the dashboard's keycloak-auth middleware (single client + plugin
# Secret) so the session cookie set on /dashboard is valid for /api and /ping too.
# Per-route middlewares would each generate their own Secret/client and the cookie
# couldn't be decrypted cross-route, causing 401s on the dashboard's API calls.
module "traefik_dashboard_api_ingress" {
  source = "../modules/ingress"

  name        = "traefik-dashboard-api"
  namespace   = kubernetes_namespace_v1.traefik_dashboard.metadata[0].name
  domain      = local.traefik_dashboard_domain
  path        = "api"
  target_port = local.traefik_dashboard_port

  existing_service_name      = "traefik-dashboard" # iac/traefik/traefik.tf
  existing_service_namespace = "traefik"

  priority = 1000

  extra_middlewares = [{
    name      = module.traefik_dashboard_ingress.auth_interactive_middleware_name
    namespace = module.traefik_dashboard_ingress.auth_interactive_middleware_namespace
  }]

  homepage = null # API paths of the dashboard host
}

module "traefik_dashboard_ping_ingress" {
  source = "../modules/ingress"

  name        = "traefik-dashboard-ping"
  namespace   = kubernetes_namespace_v1.traefik_dashboard.metadata[0].name
  domain      = local.traefik_dashboard_domain
  path        = "ping"
  target_port = local.traefik_dashboard_port

  existing_service_name      = "traefik-dashboard" # iac/traefik/traefik.tf
  existing_service_namespace = "traefik"

  priority = 1000

  extra_middlewares = [{
    name      = module.traefik_dashboard_ingress.auth_interactive_middleware_name
    namespace = module.traefik_dashboard_ingress.auth_interactive_middleware_namespace
  }]

  homepage = null # health check path
}

resource "kubernetes_manifest" "traefik_dashboard_add_prefix_middleware" {
  manifest = {
    apiVersion = "traefik.io/v1alpha1"
    kind       = "Middleware"

    metadata = {
      name      = "traefik-dashboard-add-prefix"
      namespace = kubernetes_namespace_v1.traefik_dashboard.metadata[0].name
    }

    spec = {
      addPrefix = {
        prefix = "/dashboard"
      }
    }
  }
}
