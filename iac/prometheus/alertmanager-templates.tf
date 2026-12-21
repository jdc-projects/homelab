# Alertmanager's notification templates, as a ConfigMap rather than in the
# config Secret (alertmanager-config.tf): nothing in them is sensitive, and in a
# Secret every change would show in plans only as (sensitive value).
#
# The chart mounts it (alertmanagerSpec.configMaps in prometheus.tf) at
# /etc/alertmanager/configmaps/<name>/, and the operator's config-reloader
# watches that directory, so Alertmanager reloads when it changes.
#
# email.tmpl links alert emails to Grafana instead of Alertmanager and
# Prometheus, which have no ingress. Grafana finds its datasources in those links
# by name.

locals {
  alertmanager_templates_name = "alertmanager-templates"
  alertmanager_templates_dir  = "/etc/alertmanager/configmaps/${local.alertmanager_templates_name}"

  # Same convention as iac/grafana (grafana_domain).
  grafana_url = "https://grafana.${var.server_base_domain}"

  # The Grafana datasources' names (grafana-datasource.tf), which the template's
  # links use.
  prometheus_datasource_name   = "Prometheus"
  alertmanager_datasource_name = "Prometheus Alertmanager"
}

resource "kubernetes_config_map_v1" "alertmanager_templates" {
  metadata {
    name      = local.alertmanager_templates_name
    namespace = kubernetes_namespace_v1.prometheus.metadata[0].name
  }

  data = {
    "email.tmpl" = templatefile("${path.module}/alertmanager-templates/email.tmpl", {
      grafana_url             = local.grafana_url
      prometheus_datasource   = replace(urlencode(local.prometheus_datasource_name), "+", "%20")
      alertmanager_datasource = replace(urlencode(local.alertmanager_datasource_name), "+", "%20")
    })
  }
}
