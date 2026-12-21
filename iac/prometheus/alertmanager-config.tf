# Alertmanager's configuration, as the Secret the operator reads it from.
#
# It used to be `alertmanager.config` in the helm_release values (prometheus.tf).
# The helm provider cannot mark a values file sensitive - `set_sensitive`
# only masks the `set` block, and the provider mirrors the merged values into
# computed attributes regardless, the same failure crowdsec hit in c7a0f46 -
# so every plan and apply printed the SMTP password in full, and so did the
# deploy workflow's logs.
#
# Now the release carries nothing but this Secret's name: the chart is told to
# use an existing Secret (alertmanagerSpec.useExistingSecret) and the
# Alertmanager CR points at it (alertmanagerSpec.configSecret).
# `kubernetes_secret_v1.data` is sensitive in the provider, so the config,
# password included, shows as (sensitive value).
#
# Content: SMTP email receiver for warning+ alerts. InfoInhibitor
# (severity=none) is routed to a null receiver to prevent email noise from
# internal framework alerts. Curated rules in prometheusrules.tf provide the
# alert definitions. Alertmanager reloads when this Secret changes. The email
# template is in a ConfigMap: alertmanager-templates.tf.
#
# A different name from the chart's own (`alertmanager-<release>-alertmanager`)
# on purpose: Helm deletes the resources it stops rendering during the
# upgrade, and this one has to already exist when it does.

locals {
  alertmanager_config_name = "alertmanager-config"
}

resource "kubernetes_secret_v1" "alertmanager_config" {
  metadata {
    name      = local.alertmanager_config_name
    namespace = kubernetes_namespace_v1.prometheus.metadata[0].name
  }

  data = {
    "alertmanager.yaml" = <<-EOF
      global:
        smtp_smarthost: "${var.smtp_host}:${var.smtp_port}"
        smtp_from: "alertmanager@${var.server_base_domain}"
        smtp_auth_username: "${var.smtp_username}"
        smtp_auth_password: "${var.smtp_password}"
        resolve_timeout: 5m
      inhibit_rules:
        - source_matchers:
            - 'severity = critical'
          target_matchers:
            - 'severity =~ warning|info'
          equal:
            - 'namespace'
            - 'alertname'
        - source_matchers:
            - 'severity = warning'
          target_matchers:
            - 'severity = info'
          equal:
            - 'namespace'
            - 'alertname'
        - source_matchers:
            - 'alertname = InfoInhibitor'
          target_matchers:
            - 'severity = info'
          equal:
            - 'namespace'
      route:
        group_by: ['namespace']
        group_wait: 30s
        group_interval: 5m
        repeat_interval: 12h
        receiver: 'email'
        routes:
          # Watchdog always emails (confirms Alertmanager is working)
          - receiver: 'email'
            matchers:
              - alertname = "Watchdog"
          # Drop framework alerts with no actionable severity
          # (InfoInhibitor, etc.)
          - receiver: 'null'
            matchers:
              - severity = "none"
          # Trivy's per-image level alarm stays firing for as long as an
          # image is unpatched, which for third-party images can be weeks.
          # On the 12h repeat above that is two emails a day per namespace;
          # re-notify weekly instead. A newly alerting image still sends at
          # once: a group notifies whenever its set of alerts changes.
          - receiver: 'email'
            matchers:
              - alertname = "TrivyCriticalVulnerabilities"
            repeat_interval: 168h
      receivers:
        - name: 'null'
        - name: 'email'
          email_configs:
            - to: "${var.admin_email}"
              send_resolved: true
              # Links to Grafana; see alertmanager-templates.tf.
              html: '{{ template "homelab.email.html" . }}'
      templates:
        - '${local.alertmanager_templates_dir}/*.tmpl'
    EOF
  }
}
