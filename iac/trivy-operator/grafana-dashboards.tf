# Vendored grafana.com dashboard 16337 revision 16, "Trivy Operator -
# Vulnerabilities" by dotdc (https://github.com/dotdc/grafana-dashboards-kubernetes).
# Renders the report-summary metrics (trivy_image_vulnerabilities,
# trivy_resource_configaudits, trivy_role_rbacassessments,
# trivy_image_exposedsecrets) plus the per-CVE trivy_vulnerability_id series,
# all exported by the operator and scraped via the ServiceMonitor enabled in
# trivy-operator.tf.
#
# Local changes to the upstream JSON, applied in place:
#   - the `cluster` template variable and its selectors are removed: this is a
#     single-cluster Prometheus with no `cluster` label, so the variable is
#     empty and every panel would be blank.
#   - a "Node updates" row is appended for the host patch state published by
#     k3s/unattended-upgrades.tf (node_reboot_required,
#     node_kernel_upgrade_pending, node_service_restart_pending). It shows
#     "No data" until that change is applied on the node.
#
# To update: download the new revision from grafana.com, re-apply the two
# changes above, and diff against the existing file.
#
# Dashboard CRs are created via the shared iac/modules/grafana-dashboard
# helper, which owns the grafana instance-selector contract and the
# allowCrossNamespaceImport setting (single source of truth). grafana-operator
# v5 auto-assigns each dashboard to a folder named after its namespace, so this
# lands in a "trivy-operator" folder.

module "trivy_dashboards" {
  source    = "../modules/grafana-dashboard"
  namespace = kubernetes_namespace_v1.trivy_operator.metadata[0].name

  dashboards = {
    for f in fileset("${path.module}/dashboards", "*.json") :
    trimsuffix(f, ".json") => file("${path.module}/dashboards/${f}")
  }

  depends_on = [helm_release.trivy_operator]
}
