locals {
  rustfs_bucket_name = "data"
  # Renamed from MinIO's `minio-notes.<base>` to `assets-notes.<base>`. Safe
  # because Outline stores only the attachment id in document bodies and resolves
  # the S3 host from this env at view-time. Covered by the *.<base> wildcard cert.
  rustfs_domain = "assets-notes.${var.server_base_domain}"
}

# Outline uploads server-side over the public assets-notes hostname (Traefik
# terminates TLS via the *.<base> wildcard cert); browsers read public attachments
# directly from the same host.
module "rustfs" {
  source = "../modules/rustfs"

  namespace = kubernetes_namespace_v1.outline.metadata[0].name
  buckets   = [local.rustfs_bucket_name]

  # Anonymous download on public/*, so browsers read Outline attachments without
  # auth (Outline 302-redirects public attachments to a direct S3 URL), and CORS
  # for browser uploads.
  extra_provision_commands = <<-EOT
    mc anonymous set download rustfs/${local.rustfs_bucket_name}/public/*
    # Outline uploads via browser presigned POST (cross-origin from the
    # notes host). MinIO enabled permissive CORS by default; RustFS
    # requires explicit PutBucketCors or the browser preflight fails.
    printf '%s' '<CORSConfiguration><CORSRule><AllowedOrigin>https://${local.outline_domain}</AllowedOrigin><AllowedMethod>GET</AllowedMethod><AllowedMethod>PUT</AllowedMethod><AllowedMethod>POST</AllowedMethod><AllowedMethod>HEAD</AllowedMethod><AllowedHeader>*</AllowedHeader><ExposeHeader>ETag</ExposeHeader><ExposeHeader>Content-Disposition</ExposeHeader><MaxAgeSeconds>3000</MaxAgeSeconds></CORSRule></CORSConfiguration>' > /tmp/cors.xml
    mc cors set rustfs/${local.rustfs_bucket_name} /tmp/cors.xml
  EOT

  size = "10Gi"

  # From observed usage.
  resources = {
    requests = { cpu = "10m", memory = "128Mi" }
    limits   = { cpu = "200m", memory = "768Mi" }
  }
}

module "rustfs_ingress" {
  source = "../modules/ingress"

  name      = "rustfs"
  namespace = kubernetes_namespace_v1.outline.metadata[0].name
  domain    = local.rustfs_domain

  target_port = 9000

  existing_service_name      = module.rustfs.service_name
  existing_service_namespace = kubernetes_namespace_v1.outline.metadata[0].name

  homepage = null # Outline's S3 API
}
