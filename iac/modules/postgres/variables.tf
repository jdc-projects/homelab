variable "namespace" {
  type        = string
  description = "Namespace to create the database in."
}

variable "name" {
  type        = string
  description = "Name of the CloudNativePG Cluster, e.g. \"outline-db\"."
}

variable "database" {
  type        = string
  default     = null
  description = "Database to create. Null = the name without its \"-db\"."
}

variable "owner" {
  type        = string
  default     = null
  description = "Role that owns the database. Null = a random username (or the database's name, if CloudNativePG generates the credentials)."
}

variable "do_generate_credentials" {
  type        = bool
  default     = true
  description = "Generate the credentials here, so the app's module can read them from the outputs. False leaves it to CloudNativePG, which writes them to the secret <name>-app and keeps them out of the state."
}

variable "credentials_secret_name" {
  type        = string
  default     = "db-credentials"
  description = "Name of the secret with the generated credentials (keys username and password)."
}

variable "extra_secret_data" {
  type        = map(string)
  default     = {}
  sensitive   = true
  description = "More keys for the credentials secret, e.g. a connection URL. May use this module's username and password outputs, but not host, name or database: those depend on the secret."
}

variable "instances" {
  type        = number
  default     = 2
  description = "Postgres instances: one primary, the rest replicas."
}

variable "image" {
  type = string
  # So that null also means the default.
  nullable = false
  # https://github.com/cloudnative-pg/postgres-containers/pkgs/container/postgresql
  default     = "ghcr.io/cloudnative-pg/postgresql:16.16-standard-trixie"
  description = "CloudNativePG Postgres image."
}

variable "parameters" {
  type        = map(string)
  default     = {}
  description = "postgresql.conf settings, on top of shared_buffers = 256MB. Raise the memory along with shared_buffers."
}

variable "size" {
  type        = string
  default     = "5Gi"
  description = "Size of each instance's volume."
}

variable "storage_class_name" {
  type        = string
  default     = "openebs-zfs-localpv-random"
  description = "Storage class of the volumes. The default is backed up by velero."
}

variable "resources" {
  type = object({
    requests = optional(object({
      cpu    = optional(string, "50m")
      memory = optional(string, "1Gi")
    }), {})
    limits = optional(object({
      cpu    = optional(string, "1")
      memory = optional(string, "1Gi")
    }), {})
  })
  default     = {}
  description = "Each instance's resources. Treat the defaults as a floor: size up from usage (docs/resource-sizing.md), and go lower only if usage data supports it."
}

variable "is_hibernate" {
  type        = bool
  default     = false
  description = "Whether the database should be hibernated (stopped, volumes kept)."
}
