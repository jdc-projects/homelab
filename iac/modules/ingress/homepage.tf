# Homepage (apps.<domain>) discovers routes from these annotations; see var.homepage.
# Only one IngressRoute exists per module call (internal or external), so each app is
# listed once.
locals {
  homepage_href = var.homepage == null ? null : coalesce(
    var.homepage.href,
    "https://${var.domain}${var.path == "" ? "" : "/${var.path}"}",
  )

  # Homepage looks for pods in the route's namespace. That only works when the backend runs
  # there; otherwise (external_name, or a Service in another namespace) there are none.
  homepage_has_pods = local.is_endpoint_internal && (!local.is_existing_service || var.existing_service_namespace == var.namespace)

  # "" = every pod in the namespace: the app plus its database, cache and so on.
  homepage_pod_selector = var.homepage == null ? null : (
    var.homepage.pod_selector != null ? var.homepage.pod_selector : (local.homepage_has_pods ? "" : null)
  )

  # external_name routes are devices on the LAN: ping says whether they are on, which
  # their web UIs (redirects, self-signed certs, odd status codes) do not reliably.
  homepage_ping = var.homepage == null ? null : (
    var.homepage.ping != null ? var.homepage.ping : (local.is_endpoint_internal ? null : var.external_name)
  )

  homepage_annotations = var.homepage == null ? {} : merge(
    {
      "gethomepage.dev/enabled"     = "true"
      "gethomepage.dev/name"        = var.homepage.name
      "gethomepage.dev/group"       = var.homepage.group
      "gethomepage.dev/href"        = local.homepage_href
      "gethomepage.dev/description" = var.homepage.description
      "gethomepage.dev/icon"        = var.homepage.icon
    },
    var.homepage.weight == null ? {} : { "gethomepage.dev/weight" = tostring(var.homepage.weight) },
    # No pods: "external" hides the Kubernetes status and stats (use ping or site_monitor instead).
    local.homepage_pod_selector == null ? { "gethomepage.dev/external" = "true" } : { "gethomepage.dev/pod-selector" = local.homepage_pod_selector },
    local.homepage_ping == null ? {} : { "gethomepage.dev/ping" = local.homepage_ping },
    var.homepage.site_monitor == null ? {} : { "gethomepage.dev/siteMonitor" = var.homepage.site_monitor },
    { for k, v in var.homepage.widget : "gethomepage.dev/widget.${k}" => v },
  )

  # Merged into each IngressRoute's metadata: no annotations key at all when there are none.
  homepage_metadata = length(local.homepage_annotations) == 0 ? {} : { annotations = local.homepage_annotations }
}
