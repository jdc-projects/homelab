data "http" "kubevirt_operator_yaml" {
  url = "https://github.com/kubevirt/kubevirt/releases/download/${local.kubevirt_version}/kubevirt-operator.yaml"
}

data "kubectl_file_documents" "kubevirt_operator_yaml" {
  content = data.http.kubevirt_operator_yaml.response_body
}

# Server-side apply: the kubevirts CRD in the v1.10.0 manifest is ~700KB, and
# client-side apply stores the whole body in the last-applied-configuration
# annotation, which is capped at 256KB ("metadata.annotations: Too long").
# force_conflicts keeps the previous semantics of a plain apply - the manifest
# wins - now that field ownership decides; the cdi-operator, for example,
# strips v1alpha1 and the conversion webhook from its own CRDs when no
# conversion certificate is configured, and would otherwise conflict.
resource "kubectl_manifest" "kubevirt_operator" {
  for_each = data.kubectl_file_documents.kubevirt_operator_yaml.manifests

  yaml_body         = each.value
  server_side_apply = true
  force_conflicts   = true
}
