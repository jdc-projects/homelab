variable "namespace" {
  type        = string
  description = "Namespace to create Valkey in."
}

variable "name" {
  type        = string
  default     = "valkey"
  description = "Name of the Helm release, and so of the Service."
}

variable "size" {
  type        = string
  default     = "2Gi"
  description = "Size of the data volume."
}

variable "storage_class_name" {
  type        = string
  default     = "openebs-zfs-localpv-random-no-backup"
  description = "Storage class of the data volume. The default isn't backed up, which suits caches, queues and sessions. Use openebs-zfs-localpv-random if Valkey is the app's main data store."
}

variable "maxmemory_policy" {
  type        = string
  default     = "volatile-lru"
  description = "What to evict at 75% of the memory limit. The default evicts only keys with a TTL, so queued jobs are safe. Use noeviction if Valkey is the app's main data store: it also removes the 75% cap."
}

variable "resources" {
  type = object({
    requests = optional(object({
      cpu    = optional(string, "50m")
      memory = optional(string, "32Mi")
    }), {})
    limits = optional(object({
      cpu    = optional(string, "1250m")
      memory = optional(string, "256Mi")
    }), {})
  })
  default     = {}
  description = "Valkey's resources. Treat the defaults as a floor: size up from usage (docs/resource-sizing.md), and go lower only if usage data supports it. Give the memory limit in Mi."

  validation {
    condition     = can(regex("^[0-9]+Mi$", var.resources.limits.memory))
    error_message = "The memory limit must be in Mi (e.g. \"512Mi\"): the eviction threshold is worked out from it."
  }
}

variable "metrics_resources" {
  type = object({
    requests = optional(object({
      cpu    = optional(string, "10m")
      memory = optional(string, "16Mi")
    }), {})
    limits = optional(object({
      cpu    = optional(string, "1")
      memory = optional(string, "128Mi")
    }), {})
  })
  default     = {}
  description = "The metrics sidecar's resources. The defaults are a floor, as above."
}

variable "chart_version" {
  type = string
  # 1.0.0: valkey 9.1.3 clears the perl criticals, and it is the first chart to
  # ship redis_exporter v1.88.0 (0.12.x still ships v1.79.0, CVE-2025-68121).
  default     = "1.0.0"
  description = "Version of the valkey.io Helm chart."
}
