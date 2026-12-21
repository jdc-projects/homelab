# Sentry is fronted by three IngressRoutes on one host, all via the shared
# ingress module. Sentry handles its own SSO (sentry-auth-oidc), so none of the
# routes use edge auth. They differ only in what they match and in whether the
# UK-only geoblock is attached, which the ingress module decides per route:
#
#   sentry-relay  prio 100  SDK ingestion (Relay)            world-open, DSN only
#   sentry-api    prio 100  token-authenticated API paths   world-open, token required
#   sentry-web    prio   1  everything else                 UK-only (geoblock)
#
# Traefik sends a request to the highest-priority route whose match succeeds,
# so the two open routes have to stay disjoint, and anything they don't match
# falls through to the web catch-all (the UI, /api/0/auth/*, org management,
# /api/0/relays/*, ...). A path cannot match an open route here and resolve to
# something else behind it: Traefik resolves "..", "//" and "%2e" before
# matching and forwards the cleaned path, and neither Relay nor Sentry web
# resolves ".." itself.

locals {
  # SDK ingestion: the two path shapes Relay's public store routes live under
  # (/api/store/ and /api/<project id>/...: envelopes, minidumps, CSP reports,
  # cron check-ins, chunked uploads). This is deliberately an allow-list and
  # not a prefix on /api/, because everything it matches is reachable from
  # anywhere without authentication. A DSN key is public by design (it ships
  # in browser bundles), so geoblocking ingestion was never an access control.
  #
  # /api/0/relays/* is left out on purpose. It is the Relay-to-Sentry protocol,
  # not SDK ingestion, and the chart config has SENTRY_RELAY_OPEN_REGISTRATION
  # on, so exposing it would let anyone register a Relay. It stays on the
  # UK-only web route, which serves it natively; the in-cluster Relay registers
  # with http://sentry-web:9000 directly, never through Traefik.
  sentry_ingest_path_regex = "^/api/(store/|[1-9][0-9]*/)"

  # Token-authenticated API that CI calls from outside the UK. Each entry is a
  # path after /api/0/. Nothing here grants more than its token's scopes allow,
  # but every entry is reachable from anywhere, so add only what a pipeline is
  # known to call. Verified against the callers' sources:
  #
  #   sentry-cli 3.8.4        releases, deploys, commits, chunk-upload,
  #                           artifactbundle, code-mappings, files/*, listings
  #   jianyuan/sentry 0.15.4  sentry_team / sentry_project / sentry_key
  #                           (teams/*, projects/*, projects/*/keys/*,
  #                           projects/*/teams/*) and the health check below
  #
  # A non-UK caller hitting an unlisted /api/0/ path gets the web catch-all's
  # empty 403 (geoblock). Fix that by adding the path here, not by widening a
  # prefix. Deliberately NOT listed: /api/0/auth/* (password login,
  # registration, recovery), users, auth tokens, org members and settings,
  # event and issue reading, Relay admin, and the rest of what the Terraform
  # provider can manage (integrations, alert rules, monitors, ...).
  sentry_api_public_paths = [
    "$",                                             # API index: `sentry-cli info`, token check
    "internal/health/$",                             # provider startup check; aborts on anything but 200
    "organizations/?$",                              # list orgs (`sentry-cli info`)
    "organizations/[^/]+/?$",                        # org details (read; setup wizard)
    "organizations/[^/]+/(projects|repos|teams)/?$", # project / repo / team listing
    "organizations/[^/]+/(releases|chunk-upload|artifactbundle|code-mappings)/",
    "teams/[^/]+/[^/]+/?$",                   # team: get / update / delete
    "teams/[^/]+/[^/]+/projects/?$",          # create a project in a team
    "projects/[^/]+/[^/]+/?$",                # project: get / update / delete
    "projects/[^/]+/[^/]+/(releases|files)/", # release files, dSyms/DIFs, source maps, artifact bundles
    "projects/[^/]+/[^/]+/keys(/[^/]+)?/?$",  # DSN keys: list / create / get / update / delete
    "projects/[^/]+/[^/]+/teams/[^/]+/?$",    # link / unlink a team to a project
  ]
  sentry_api_path_regex = "^/api/0/(${join("|", local.sentry_api_public_paths)})"
}

module "sentry_relay_ingress" {
  source = "../modules/ingress"

  name      = "sentry-relay"
  namespace = local.ns
  domain    = local.sentry_domain

  path         = local.sentry_ingest_path_regex
  path_matcher = "PathRegexp"
  priority     = 100

  existing_service_name      = local.sentry_relay_svc
  existing_service_namespace = local.ns
  target_port                = local.sentry_relay_port

  # World-open on purpose: SDKs (browser ones included) report from wherever
  # users are. CrowdSec stays on; its AppSec half stays off because SDK payloads
  # trip the WAF rules.
  do_enable_geoblock = false

  auth_mode                         = "none"
  do_enable_crowdsec_bouncer_appsec = false

  homepage = null # ingest API
}

module "sentry_api_ingress" {
  source = "../modules/ingress"

  name      = "sentry-api"
  namespace = local.ns
  domain    = local.sentry_domain

  path         = local.sentry_api_path_regex
  path_matcher = "PathRegexp"
  priority     = 100

  existing_service_name      = local.sentry_web_svc
  existing_service_namespace = local.ns
  target_port                = local.sentry_web_port

  # World-open: CI runs outside the UK and Sentry's own token check is the
  # gate. An edge key was considered and ruled out, because the UI calls these
  # same paths with a session cookie.
  do_enable_geoblock = false

  auth_mode                         = "none"
  do_enable_crowdsec_bouncer_appsec = false

  homepage = null # API paths of the Sentry host
}

module "sentry_web_ingress" {
  source = "../modules/ingress"

  name      = "sentry-web"
  namespace = local.ns
  domain    = local.sentry_domain

  # Host-only catch-all.
  path     = ""
  priority = 1

  existing_service_name      = local.sentry_web_svc
  existing_service_namespace = local.ns
  target_port                = local.sentry_web_port

  auth_mode                         = "none"
  do_enable_crowdsec_bouncer_appsec = false

  homepage = {
    name        = "Sentry"
    group       = "Observability"
    description = "Error tracking"
    icon        = "sentry.png"
  }

  depends_on = [module.sentry_relay_ingress]
}
