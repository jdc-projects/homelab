locals {
  # =========================================================================
  # Sentry application images
  # =========================================================================

  # Sentry Django image.
  # Custom image with OIDC SSO (Keycloak) via the sentry-auth-oidc plugin.
  # Source: https://github.com/jdc-projects/sentry-oidc
  # The tag is `<Sentry version>-oidc-<plugin version>`, and the Sentry version
  # has to be the chart's appVersion: every other component runs on that.
  sentry_image = "ghcr.io/jdc-projects/sentry-oidc:sentry-26.11.0-oidc-9.1.1"

  # =========================================================================
  # Infrastructure images
  # =========================================================================

  # ClickHouse SSE2-baseline build for Ivy Bridge nodes (no AVX2).
  # The upstream ClickHouse binary requires AVX2; this image provides a
  # compatible build of the same version.
  # Source: https://github.com/jdc-projects/clickhouse-compat
  clickhouse_compat_image = "ghcr.io/jdc-projects/clickhouse-compat:compat-2c267f1f2f48-img-1.0.0"

  # CloudNative-PG Postgres image.
  # Tags: https://github.com/cloudnative-pg/postgresql-containers/pkgs/container/postgresql
  postgres_image = "ghcr.io/cloudnative-pg/postgresql:16.16-standard-trixie"

  # MinIO mc client — used in RustFS bucket provisioning jobs.
  # Releases: https://github.com/minio/mc/releases
  minio_mc_image = "minio/mc:RELEASE.2025-08-13T08-35-41Z"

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
  # 37.0.1 is appVersion 26.11.0, which every component but the Django image
  # takes by default: snuba has nine fixable criticals at 26.7.1 and none from
  # 26.10.1, and the memcached subchart moves to 1.6.45. None of the breaking
  # changes between 33 and 37 touch this module (bundled Kafka, Redis and
  # PgBouncer images, plaintext credentials), and 26.7.0 is the last hard stop
  # in Sentry's upgrade list, so 26.7.1 -> 26.11.0 crosses none.
  sentry_chart_version = "37.0.1"

  # Valkey chart. 1.0.0: valkey 9.1.3 clears the perl criticals, and it is the first
  # chart to ship redis_exporter v1.88.0 (0.12.x still ships v1.79.0,
  # CVE-2025-68121). It also moves the config to a memory-backed emptyDir and
  # uses Recreate, which is fine for a single-replica cache.
  # https://valkey.io/valkey-helm/
  valkey_chart_version = "1.0.0"

  # RustFS chart (object storage). 1.0.7 ships rustfs 1.0.7, which clears
  # brotli CVE-2026-111497; it renders the same objects as 0.9.0 apart from
  # the image.
  # https://charts.rustfs.com/
  rustfs_chart_version = "1.0.7"

  # =========================================================================
  # CR-based application versions
  # =========================================================================

  # Kafka version (Strimzi Kafka CR spec.kafka.version). Strimzi 1.3.1 supports
  # 4.2.0-4.3.2; 4.1.x is no longer supported, and the 0.51.0-kafka-4.2.0 image
  # still carried four criticals where 1.3.1-kafka-4.2.2 has none.
  # Releases: https://kafka.apache.org/downloads
  kafka_version = "4.2.2"
}
