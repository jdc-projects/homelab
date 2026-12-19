variable "namespace" {
  type        = string
  description = "Namespace to create RustFS in (one per namespace). It needs a LimitRange with container defaults, as the chart sets no resources on its init container."
}

variable "buckets" {
  type        = list(string)
  description = "Buckets to create."
}

variable "extra_provision_commands" {
  type        = string
  default     = ""
  description = "Shell commands to run once the buckets exist, e.g. to set CORS. mc is available, with this server as the alias \"rustfs\". Must be safe to re-run."
}

variable "size" {
  type        = string
  description = "Size of the data volume."
}

variable "storage_class_name" {
  type        = string
  default     = "openebs-zfs-localpv-bulk"
  description = "Storage class of the data volume. The default is backed up by velero; use a *-no-backup class for data that isn't worth restoring."
}

variable "pvc_name" {
  type        = string
  default     = "rustfs"
  description = "Name of the data volume's claim."
}

variable "resources" {
  type = object({
    requests = optional(object({
      cpu    = optional(string, "10m")
      memory = optional(string, "64Mi")
    }), {})
    limits = optional(object({
      cpu    = optional(string, "2")
      memory = optional(string, "512Mi")
    }), {})
  })
  default     = {}
  description = "RustFS's resources. Treat the defaults as a floor: size up from usage (docs/resource-sizing.md), and go lower only if usage data supports it. Writes burst far above the average, hence the CPU limit."
}

variable "chart_version" {
  type = string
  # 1.0.7 ships rustfs 1.0.7, which clears brotli CVE-2026-111497.
  default     = "1.0.7"
  description = "Version of the RustFS Helm chart."
}

variable "mc_image" {
  type = string
  # https://github.com/minio/mc/releases
  default     = "minio/mc:RELEASE.2025-08-13T08-35-41Z"
  description = "Image of mc, the S3 client that creates the buckets."
}
