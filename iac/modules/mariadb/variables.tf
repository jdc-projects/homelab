variable "namespace" {
  type        = string
  description = "Namespace to create the database in."
}

variable "name" {
  type        = string
  description = "Name of the MariaDB resource, e.g. \"erpnext-db\"."
}

variable "is_new" {
  type        = bool
  default     = false
  description = "Set to true to create a brand new database, then remove it and apply again. Otherwise a newly created database is restored from its backup volume, and gets stuck if there is no backup on it."
}

variable "replicas" {
  type        = number
  default     = 2
  description = "MariaDB instances: one primary, the rest replicas."

  validation {
    condition     = var.replicas >= 2
    error_message = "At least 2: the module always sets up replication."
  }
}

variable "image" {
  type        = string
  default     = "mariadb:12.3.2"
  description = "MariaDB image."
}

variable "operator_image" {
  type        = string
  default     = "ghcr.io/mariadb-operator/mariadb-operator:26.6.0"
  description = "mariadb-operator's image, which also runs beside each instance. Keep the tag in step with chart_version in iac/mariadb-operator; changing it restarts the instances one at a time."
}

variable "size" {
  type        = string
  description = "Size of each instance's volume."
}

variable "storage_class_name" {
  type        = string
  default     = "openebs-zfs-localpv-random"
  description = "Storage class of the instances' volumes. Velero skips them whatever the class."
}

variable "backup_size" {
  type        = string
  default     = null
  description = "Size of the nightly backup volume, which holds backup_max_retention's worth of full backups. Null = the same as size."
}

variable "backup_storage_class_name" {
  type        = string
  default     = "openebs-zfs-localpv-random"
  description = "Storage class of the backup volume. Must be one velero backs up."
}

variable "backup_max_retention" {
  type        = string
  default     = "168h"
  description = "How long backups are kept on the volume. Each backup run deletes older ones, so the newest is never deleted."
}

variable "resources" {
  type = object({
    requests = optional(object({
      cpu    = optional(string, "10m")
      memory = optional(string, "256Mi")
    }), {})
    limits = optional(object({
      cpu    = optional(string, "1")
      memory = optional(string, "1Gi")
    }), {})
  })
  default     = {}
  description = "Each instance's resources. Treat the defaults as a floor: size up from usage (docs/resource-sizing.md), and go lower only if usage data supports it."
}

variable "root_password_secret_name" {
  type        = string
  default     = "mariadb-root-password"
  description = "Name of the secret with the generated root password (key password)."
}

variable "metrics_password_secret_name" {
  type        = string
  default     = "mariadb-metrics-password"
  description = "Name of the secret with the metrics user's generated password (key password)."
}
