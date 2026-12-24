locals {
  # =========================================================================
  # Sentry application images
  # =========================================================================

  # Sentry Django image.
  # Custom image with OIDC SSO (Keycloak) via the sentry-auth-oidc plugin.
  # Source: https://github.com/jdc-projects/sentry-oidc
  # The tag is `<Sentry version>-oidc-<plugin version>`, and the Sentry version
  # has to be the chart's appVersion: every other component runs on that.
  sentry_image = "ghcr.io/jdc-projects/sentry-oidc:sentry-26.12.2-oidc-9.1.1"

  # =========================================================================
  # Infrastructure images
  # =========================================================================

  # ClickHouse SSE2-baseline build for Ivy Bridge nodes (no AVX2).
  # The upstream ClickHouse binary requires AVX2; this image provides a
  # compatible build of the 26.8 LTS branch (this one is 26.8.76.4). Snuba checks
  # for a minimum version, 26.8.36.3 as of 26.12: see CLICKHOUSE_SERVER_MIN_VERSION
  # in getsentry/snuba before bumping Sentry.
  # Source: https://github.com/jdc-projects/clickhouse-compat
  clickhouse_compat_image = "ghcr.io/jdc-projects/clickhouse-compat:compat-1574bb24eb1b-img-1.0.0"

  # kubectl image for ClickHouse provisioning job.
  # https://hub.docker.com/r/alpine/kubectl/tags
  # 1.37.3 is the cluster's own Kubernetes version, and clears the three
  # criticals 1.33.4 carries (openssl, Go stdlib); 1.35 and 1.36 still have one.
  kubectl_image = "alpine/kubectl:1.37.3"

  # =========================================================================
  # Helm chart versions
  # =========================================================================

  # Sentry chart (sentry-kubernetes/charts).
  # https://github.com/sentry-kubernetes/charts
  # 37.3.0 is appVersion 26.12.2, which every component but the Django image
  # takes by default. It fixes an SSRF in Symbolicator and a file disclosure in
  # SAML SSO, and launchpad moves to a distroless image. 26.7.0 is the last hard
  # stop in Sentry's upgrade list.
  sentry_chart_version = "37.3.0"

  # =========================================================================
  # CR-based application versions
  # =========================================================================

  # Kafka version (Strimzi Kafka CR spec.kafka.version). Strimzi 1.4.0 supports
  # 4.3.0-4.4.0; 4.2.x is no longer supported.
  # Releases: https://kafka.apache.org/downloads
  kafka_version = "4.3.2"
}
