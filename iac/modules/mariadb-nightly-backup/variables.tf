variable "namespace" {
  description = "Namespace of the MariaDB CR."
  type        = string
}

variable "mariadb_name" {
  description = "Name of the MariaDB CR to back up."
  type        = string
}

variable "data_size" {
  description = "Size of each of the MariaDB's own data volumes."
  type        = string
}

variable "data_storage_class_name" {
  description = "Storage class of the MariaDB's own data volumes."
  type        = string
  default     = "openebs-zfs-localpv-random"
}

variable "backup_size" {
  description = "Size of the backup volume. It holds max_retention's worth of full backups."
  type        = string
}

variable "backup_storage_class_name" {
  description = "Storage class of the backup volume. Must be one velero backs up."
  type        = string
  default     = "openebs-zfs-localpv-random"
}

variable "max_retention" {
  description = "How long backups are kept on the volume. Each backup run deletes older ones, so the newest is never deleted."
  type        = string
  default     = "168h"
}
