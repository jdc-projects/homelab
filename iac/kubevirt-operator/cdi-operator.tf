data "http" "cdi_operator_yaml" {
  url = "https://github.com/kubevirt/containerized-data-importer/releases/download/${local.cdi_version}/cdi-operator.yaml"
}

data "kubectl_file_documents" "cdi_operator_yaml" {
  content = data.http.cdi_operator_yaml.response_body
}

# The upstream manifest sets no resource limits on the cdi-operator Deployment (and
# only a token request), so its containers get requests ~ 7-day p95 and limits
# ~ 1.5x the 30-day peak here. The CRD loses its old version
# (see below). Every other document is applied unchanged.
locals {
  cdi_operator_resources = { requests = { cpu = "25m", memory = "256Mi" }, limits = { cpu = "1500m", memory = "384Mi" } }

  cdi_operator_docs = {
    for k, v in data.kubectl_file_documents.cdi_operator_yaml.manifests : k => (
      yamldecode(v).kind == "Deployment" ? yamlencode(merge(yamldecode(v), {
        spec = merge(yamldecode(v).spec, {
          template = merge(yamldecode(v).spec.template, {
            spec = merge(yamldecode(v).spec.template.spec, {
              containers = [
                for c in yamldecode(v).spec.template.spec.containers :
                merge(c, { resources = local.cdi_operator_resources })
              ]
            })
          })
        })
      })) :
      # cdi-operator removes the old v1alpha1 version from its own CRD as soon as
      # it's applied, so leave it out here or every plan shows a change.
      yamldecode(v).kind == "CustomResourceDefinition" ? yamlencode(merge(yamldecode(v), {
        spec = merge(yamldecode(v).spec, {
          versions = [for ver in yamldecode(v).spec.versions : ver if ver.name != "v1alpha1"]
        })
      })) : v
    )
  }
}

# server_side_apply / force_conflicts: see kubevirt-operator.tf.
resource "kubectl_manifest" "cdi_operator" {
  for_each = local.cdi_operator_docs

  yaml_body         = each.value
  server_side_apply = true
  force_conflicts   = true
}
