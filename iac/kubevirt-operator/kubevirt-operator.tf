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
# The upstream manifest sets no resource limits on the virt-operator Deployment (and
# only a token request), so its containers get requests ~ 7-day p95 and limits
# ~ 1.5x the 30-day peak here. Every other document is applied unchanged.
locals {
  kubevirt_operator_resources = { requests = { cpu = "100m", memory = "512Mi" }, limits = { cpu = "2500m", memory = "768Mi" } }

  kubevirt_operator_docs = {
    for k, v in data.kubectl_file_documents.kubevirt_operator_yaml.manifests : k => (
      yamldecode(v).kind == "Deployment" ? yamlencode(merge(yamldecode(v), {
        spec = merge(yamldecode(v).spec, {
          template = merge(yamldecode(v).spec.template, {
            spec = merge(yamldecode(v).spec.template.spec, {
              containers = [
                for c in yamldecode(v).spec.template.spec.containers :
                merge(c, { resources = local.kubevirt_operator_resources })
              ]
            })
          })
        })
      })) : v
    )
  }
}

resource "kubectl_manifest" "kubevirt_operator" {
  for_each = local.kubevirt_operator_docs

  yaml_body         = each.value
  server_side_apply = true
  force_conflicts   = true
}
