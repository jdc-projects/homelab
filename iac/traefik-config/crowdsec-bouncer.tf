data "cloudflare_ip_ranges" "cloudflare" {}

resource "kubernetes_manifest" "crowdsec_bouncer_traefik_plugin_middleware" {
  manifest = {
    apiVersion = "traefik.io/v1alpha1"
    kind       = "Middleware"

    metadata = {
      name      = "crowdsec-bouncer"
      namespace = data.terraform_remote_state.traefik.outputs.traefik_namespace
    }

    spec = {
      plugin = {
        crowdsec-bouncer = {
          Enabled               = "true"
          LogLevel              = "INFO"
          CrowdsecMode          = "stream"
          CrowdsecAppsecEnabled = "true"
          CrowdsecAppsecHost    = "${data.terraform_remote_state.crowdsec.outputs.crowdsec_helm_release_name}-appsec-service.${data.terraform_remote_state.crowdsec.outputs.crowdsec_namespace}:7422"
          CrowdsecLapiScheme    = "http"
          CrowdsecLapiHost      = "${data.terraform_remote_state.crowdsec.outputs.crowdsec_helm_release_name}-service.${data.terraform_remote_state.crowdsec.outputs.crowdsec_namespace}:8080"
          CrowdsecLapiKey       = data.terraform_remote_state.crowdsec.outputs.traefik_api_key
          # Fail fast when LAPI/AppSec cannot answer. The plugin default 10s let
          # a wedged appsec engine stall every edge request for a full 10s
          # before the fail-closed 403 (reproduced 2026-10-29 during an OCIS
          # upload). Baseline bouncer overhead is <100ms, so 5s is generous
          # headroom. Deliberately still fail-closed (no fail-open).
          HTTPTimeoutSeconds = "5"
          # ...which these two are what actually decides. UnreachableBlock
          # governs a call to the engine that errors or times out (the
          # fail-closed 403 above), FailureBlock one that answers 500. Both
          # are the plugin's defaults as of v1.6.0, so until now that policy
          # lived in upstream code, not here: a plugin bump that flips either
          # default would quietly let requests through while AppSec is down.
          # Pinned so that becomes a reviewed change.
          CrowdsecAppsecUnreachableBlock = "true"
          CrowdsecAppsecFailureBlock     = "true"
          # Consecutive failed polls of the LAPI (one a minute) to tolerate
          # before the whole edge fails closed. The plugin default of 0 flips
          # on the FIRST failure, so an LAPI restart that straddled a poll
          # would 403 every app until the next one, a minute later - which is
          # why the LAPI rollout on 2026-12-04 had to be timed between polls.
          # Three buys about 3 minutes: longer than a LAPI rollout, short
          # enough that a genuinely dead LAPI still fails closed. Bans already
          # streamed stay enforced in the meantime; only new ones arrive late.
          # The appsec engine needs no such grace - it already serves through
          # an LAPI outage.
          #
          # Read once, at Traefik startup: the poll timer is a plugin global
          # created by the first middleware Traefik instantiates, and it keeps
          # that instance's value. Reloading this Middleware does not change
          # the running timer; only a Traefik restart does.
          UpdateMaxFailure = "3"
          ClientTrustedIPs = [
            "192.168.100.0/24",
          ]
          ForwardedHeadersTrustedIPs = flatten(data.cloudflare_ip_ranges.cloudflare.ipv4_cidrs) # flatten is required to prevent an error for some reason...
        }
      }
    }
  }
}

resource "kubernetes_manifest" "crowdsec_bouncer_without_appsec_traefik_plugin_middleware" {
  manifest = {
    apiVersion = "traefik.io/v1alpha1"
    kind       = "Middleware"

    metadata = {
      name      = "crowdsec-bouncer-without-appsec"
      namespace = data.terraform_remote_state.traefik.outputs.traefik_namespace
    }

    spec = {
      plugin = {
        crowdsec-bouncer = {
          Enabled               = "true"
          LogLevel              = "INFO"
          CrowdsecMode          = "stream"
          CrowdsecAppsecEnabled = "false"
          CrowdsecLapiScheme    = "http"
          CrowdsecLapiHost      = "${data.terraform_remote_state.crowdsec.outputs.crowdsec_helm_release_name}-service.${data.terraform_remote_state.crowdsec.outputs.crowdsec_namespace}:8080"
          CrowdsecLapiKey       = data.terraform_remote_state.crowdsec.outputs.traefik_api_key
          # Must match the crowdsec-bouncer middleware above - the plugin only
          # honours one effective instance for shared parameters.
          HTTPTimeoutSeconds = "5"
          # Same shared-parameter rule, and more so: the poll timer that acts
          # on this is created once per Traefik process by whichever middleware
          # is instantiated first, so only one of the two values is ever read.
          # Keep them identical.
          UpdateMaxFailure = "3"
          ClientTrustedIPs = [
            "192.168.100.0/24",
          ]
          ForwardedHeadersTrustedIPs = flatten(data.cloudflare_ip_ranges.cloudflare.ipv4_cidrs) # flatten is required to prevent an error for some reason...
        }
      }
    }
  }
}
