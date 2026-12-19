# Edge TLS certificate expiry alerting, owned by the homelab. (Apps used to
# alert on this themselves - xitter's XitterCertExpiringSoon existed only
# because "the homelab defines no cert-expiry alert of its own"; it can retire
# its rule now that this exists.)
#
# The inner `max by (cn, sans)` dedupes to the newest expiry per certificate
# CN before taking the min. Do NOT simplify to plain
# `min(traefik_tls_certs_not_after)`: Traefik never deletes the series of a
# replaced certificate (upstream bug traefik/traefik#8606), so after each
# in-place cert-manager renewal the old serial's gauge leaks into Prometheus
# with its stale notAfter and a plain min() false-fires on the ghost series
# (e.g. XitterCertExpiringSoon on 2026-09-11). With the per-CN dedupe a real
# renewal failure still leaves exactly one old series per CN and still alerts.
resource "kubernetes_manifest" "traefik_tls_cert_expiry_rule" {
  manifest = {
    apiVersion = "monitoring.coreos.com/v1"
    kind       = "PrometheusRule"

    metadata = {
      name      = "traefik-tls-cert-expiry"
      namespace = kubernetes_namespace_v1.traefik.metadata[0].name
    }

    spec = {
      groups = [
        {
          name = "traefik.tls"
          rules = [
            {
              alert = "EdgeTLSCertExpiringSoon"
              # Plain min() false-positives after in-place cert renewals per
              # traefik#8606 (leaked stale-serial gauge series) - see the
              # comment at the top of this file.
              expr  = "min(max by (cn, sans) (traefik_tls_certs_not_after)) - time() < 14 * 24 * 3600"
              "for" = "1h"
              labels = {
                severity = "warning"
              }
              annotations = {
                summary     = "Edge TLS certificate expiring within 14 days"
                description = "The newest certificate for CN {{ $labels.cn }} served by the edge Traefik (namespace traefik) expires in {{ $value | humanizeDuration }}. If cert-manager is healthy it should already be renewing it; check Certificate/wildcard and secret wildcard-cert in namespace traefik."
              }
            }
          ]
        }
      ]
    }
  }
}

# Edge requests the CrowdSec bouncer failed closed after a timeout.
#
# When the bouncer's call to the AppSec engine errors or exceeds
# HTTPTimeoutSeconds (iac/traefik-config/crowdsec-bouncer.tf) it answers 403
# without ever contacting the service, and logs only "appsecQuery:unreachable"
# at INFO. Real bans also answer 403, but within ~100ms, so duration is what
# tells the two apart: the entrypoint histogram's buckets are 0.1/0.3/1.2/5s
# and a timeout lands at HTTPTimeoutSeconds, so "403s slower than 1.2s" is
# exactly the fail-closed set. Checked against real data: the expression fires
# for the 2026-12-04 12:37Z coder OIDC callback (one request, 5.004s) and for
# nothing else in the preceding 7 days.
#
# Deliberately entrypoint-level: router metrics are not exported, and the
# service-level counters never see these requests because they stop at the
# middleware. Note the scope - this catches a stalled engine, not an absent
# one. With the appsec pod down the connection is refused immediately, the
# 403s are fast and this stays silent; pod health is the kube alerts' job.
resource "kubernetes_manifest" "traefik_bouncer_fail_closed_rule" {
  manifest = {
    apiVersion = "monitoring.coreos.com/v1"
    kind       = "PrometheusRule"

    metadata = {
      name      = "traefik-bouncer-fail-closed"
      namespace = kubernetes_namespace_v1.traefik.metadata[0].name
    }

    spec = {
      groups = [
        {
          name = "traefik.bouncer"
          rules = [
            {
              alert = "EdgeBouncerFailingClosed"
              expr  = <<-EOT
                sum by (entrypoint) (increase(traefik_entrypoint_request_duration_seconds_bucket{entrypoint="websecure",code="403",le="+Inf"}[10m]))
                  - ignoring (le) sum by (entrypoint) (increase(traefik_entrypoint_request_duration_seconds_bucket{entrypoint="websecure",code="403",le="1.2"}[10m])) > 0.5
              EOT
              # The 10m window holds a single event above the threshold for
              # ~10 minutes, so a short `for` rides out scrape jitter without
              # delaying the page.
              "for" = "2m"
              labels = {
                severity = "warning"
              }
              annotations = {
                summary     = "Edge requests are being 403'd after the CrowdSec bouncer timed out"
                description = "About {{ $value | humanize }} request(s) at the websecure entrypoint in the last 10m got a 403 that took longer than 1.2s: the bouncer waited HTTPTimeoutSeconds (5s) for the AppSec engine and failed closed. Users see a bare 403 on any app, e.g. on an OIDC callback. Check the appsec pod (kubectl -n crowdsec logs deploy/crowdsec-appsec) and Traefik's log for appsecQuery:unreachable; the Crowdsec Overview dashboard's AppSec row shows the engine's own latency and rule hits."
              }
            }
          ]
        }
      ]
    }
  }
}
