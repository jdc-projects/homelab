variable "namespace" {
  type        = string
  description = "Namespace to deploy Temporal resources into."
}

variable "name_prefix" {
  type        = string
  default     = "temporal"
  description = "Name prefix for all resources."
}

variable "db_instances" {
  type        = number
  default     = 1
  description = "Number of CNPG instances for the Temporal database."
}

variable "is_db_hibernate" {
  type        = bool
  default     = false
  description = "Whether the Temporal DB should be in hibernate mode."
}

variable "es_host" {
  type        = string
  default     = null
  description = "OpenSearch host for advanced visibility. Null = SQL-only visibility."
}

variable "es_version" {
  type        = string
  default     = "v7"
  description = "Elasticsearch/OpenSearch version for Temporal index templates."
}

variable "db_image" {
  type        = string
  default     = null
  description = "CloudNativePG Postgres image. Null = the postgres module's default."
}

variable "server_image" {
  type        = string
  default     = "temporalio/auto-setup:1.26.2"
  description = "Temporal server (auto-setup) image. Releases: https://github.com/temporalio/temporal/releases"
}

variable "ui_image" {
  type        = string
  default     = "temporalio/ui:2.47.2"
  description = "Temporal UI image. Releases: https://github.com/temporalio/ui/releases"
}

variable "cors_origins" {
  type        = string
  default     = null
  description = "CORS origins for Temporal UI, e.g. https://posthog.example.com."
}

variable "ui_domain" {
  type        = string
  default     = null
  description = "Domain for Temporal UI ingress. Null = UI not exposed externally."
}

variable "ui_homepage" {
  type = object({
    name        = string
    group       = string
    description = optional(string, "")
    icon        = optional(string, "si-temporal")
  })
  default     = { name = "Temporal", group = "Infrastructure", description = "Workflow engine UI" }
  description = "The UI's card on the Homepage dashboard: the ingress module's `homepage` input. Null = not listed. Only used when ui_domain is set."
}

variable "ingress_module_source" {
  type        = string
  default     = "git::https://github.com/jdc-projects/homelab.git//iac/modules/ingress?ref=main"
  description = "Source for the ingress submodule used by the optional Temporal UI ingress. Default points at the published git ref; in-repo consumers override with \"../ingress\" to use the local copy."
}

variable "kubeconfig_path" {
  type        = string
  default     = "../cluster.yml"
  description = "Path to the kubeconfig used to read remote state from the kubernetes backend, forwarded to the ingress submodule. Resolved relative to the directory tofu runs in. In-repo callers use the default; external consumers override with their own path."
}
