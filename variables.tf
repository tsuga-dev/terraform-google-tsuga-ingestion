variable "project_id" {
  description = "GCP project ID where the collector runs."
  type        = string
}

variable "region" {
  description = "GCP region for Cloud Run."
  type        = string
}

variable "prefix" {
  description = "Base name for Cloud Run services and Secrets."
  type        = string
  default     = "tsuga"
}

variable "collection_interval" {
  description = "How often to pull metrics from Cloud Monitoring (e.g., 60s)."
  type        = string
  default     = "300s"
}

variable "tsuga_intake_url" {
  description = "TSUGA OTLP/HTTP ingestion endpoint."
  type        = string
}

variable "tsuga_api_key" {
  description = "Tsuga API Key for integration. Written to Secret Manager through a write-only argument, so it never appears in the Terraform state or plan. When rotating it, also increment `tsuga_api_key_version`. Mutually exclusive with `tsuga_api_key_secret_id`."
  type        = string
  default     = null
  sensitive   = true
  ephemeral   = true
}

variable "tsuga_api_key_version" {
  description = "Increment this whenever `tsuga_api_key` changes. Terraform cannot diff the write-only key value, so this number is what triggers writing a new secret version."
  type        = number
  default     = 1
}

variable "tsuga_api_key_secret_id" {
  description = "ID of an existing Secret Manager secret holding the Tsuga API key, in the form `projects/<project>/secrets/<secret-id>`. When set, the key never passes through Terraform: the module manages neither the secret nor its versions, and only grants the collector service account access to it. Mutually exclusive with `tsuga_api_key`."
  type        = string
  default     = null

  validation {
    condition     = (var.tsuga_api_key == null) != (var.tsuga_api_key_secret_id == null)
    error_message = "Set exactly one of tsuga_api_key or tsuga_api_key_secret_id."
  }

  validation {
    condition     = var.tsuga_api_key_secret_id == null || can(regex("^projects/[^/]+/secrets/[^/]+$", var.tsuga_api_key_secret_id))
    error_message = "tsuga_api_key_secret_id must have the form projects/<project>/secrets/<secret-id>."
  }
}

variable "enable_logs" {
  description = "Enable log collection from GCP to Tsuga."
  type        = bool
  default     = true
}

variable "enable_metrics" {
  description = "Enable metrics collection from GCP to Tsuga."
  type        = bool
  default     = true
}

variable "logs_min_instances" {
  description = "Minimum number of logs collector instances to keep warm."
  type        = number
  default     = 1
}

variable "logs_max_instances" {
  description = "Maximum number of logs collector instances. The metrics service always runs as a single instance regardless of this setting."
  type        = number
  default     = 10
  nullable    = true
}

variable "log_filter" {
  description = "Inclusion filter for the log sink, written in the Logging query language (https://cloud.google.com/logging/docs/routing/overview#inclusion-filters). Defaults to null, which routes every log entry in the project to Tsuga."
  type        = string
  default     = null
}

variable "otel_service_account_email" {
  description = "Existing service account for the metrics-collecting Cloud Run service. If not set, one will be created automatically."
  type        = string
  default     = null
}

variable "pubsub_ack_deadline_seconds" {
  description = "Pub/Sub acknowledgement deadline in seconds. Must be between 10 and 600."
  type        = number
  default     = 120
}

variable "resource_attributes" {
  description = "Stable resource attributes for grouping exported telemetry, such as `service.namespace`, `business.unit`, or `data.classification`."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "vpc_access" {
  description = "Routes the collectors' egress through a VPC with Direct VPC egress. Set `network` and/or `subnetwork` (at least one). If you set only `network`, Cloud Run will assume the value of `subnetwork` to be the same. If you set only `subnetwork`, Cloud Run will look up which VPC owns that subnet. `egress` defaults to ALL_TRAFFIC so all outbound traffic is subject to the VPC's routes and firewall rules; PRIVATE_RANGES_ONLY sends only RFC 1918 traffic through the VPC. `tags` applies network tags to the instances for firewall targeting. Defaults to null: the default serverless egress, not routed through any VPC."
  type = object({
    network    = optional(string)
    subnetwork = optional(string)
    tags       = optional(list(string))
    egress     = optional(string, "ALL_TRAFFIC")
  })
  default = null

  validation {
    condition     = var.vpc_access == null ? true : (var.vpc_access.network != null || var.vpc_access.subnetwork != null)
    error_message = "vpc_access requires at least one of network or subnetwork."
  }

  validation {
    condition = var.vpc_access == null ? true : alltrue([
      for value in [var.vpc_access.network, var.vpc_access.subnetwork] :
      trimspace(value) != "" if value != null
    ])
    error_message = "vpc_access.network and vpc_access.subnetwork must not be blank when set; omit them instead."
  }

  validation {
    condition     = var.vpc_access == null ? true : contains(["ALL_TRAFFIC", "PRIVATE_RANGES_ONLY"], var.vpc_access.egress)
    error_message = "vpc_access.egress must be \"ALL_TRAFFIC\" or \"PRIVATE_RANGES_ONLY\"."
  }

  validation {
    condition     = var.universe_domain == null || var.vpc_access != null
    error_message = "vpc_access is required when universe_domain is set: Trusted Partner Cloud universes have no default serverless egress, so Cloud Run rejects a service without it."
  }

  validation {
    condition     = var.universe_domain == null || var.vpc_access == null || var.vpc_access.egress == "ALL_TRAFFIC"
    error_message = "vpc_access.egress must be \"ALL_TRAFFIC\" when universe_domain is set: Trusted Partner Cloud universes reject PRIVATE_RANGES_ONLY for Direct VPC egress."
  }
}

variable "universe_domain" {
  description = "Google Cloud universe the collectors talk to, for Trusted Partner Cloud deployments (`myuniverse.example`). Set the same value on the google provider in your root module. Defaults to null, the public `googleapis.com` universe."
  type        = string
  default     = null

  validation {
    condition     = var.universe_domain == null ? true : can(regex("^[a-z0-9.-]+\\.[a-z]{2,}$", var.universe_domain))
    error_message = "universe_domain must be a bare domain such as myuniverse.example, without a scheme or trailing slash."
  }
}

variable "otel_collector_image" {
  description = "Container image for the OTel collectors. Override to pull from a registry reachable from your universe. Must be 0.155.0 or later when `universe_domain` is set."
  type        = string
  # renovate: datasource=docker depName=otel/opentelemetry-collector-contrib
  default = "otel/opentelemetry-collector-contrib:0.164.0"
}

variable "otel_collector_log_level" {
  description = "Minimum level of the collectors' own logs, which are also sent to Tsuga. One of `debug`, `info`, `warn` or `error`. `debug` is very verbose: use it only to troubleshoot."
  type        = string
  default     = "info"
  nullable    = false

  validation {
    condition     = contains(["debug", "info", "warn", "error"], var.otel_collector_log_level)
    error_message = "otel_collector_log_level must be \"debug\", \"info\", \"warn\" or \"error\"."
  }
}

variable "otel_collector_metrics_temporality" {
  description = "Temporality of the counters and histograms among the collectors' own metrics (`otelcol_*`): `delta` or `cumulative`. It does not change the collected GCP metrics. Versions before this variable sent `cumulative`: see its changelog entry for the charts and monitors to check."
  type        = string
  default     = "delta"
  nullable    = false

  validation {
    condition     = contains(["delta", "cumulative"], var.otel_collector_metrics_temporality)
    error_message = "otel_collector_metrics_temporality must be \"delta\" or \"cumulative\"."
  }
}

variable "additional_metric_prefixes" {
  description = "Cloud Monitoring metric type prefixes to collect on top of the built-in ones, such as `apigee.googleapis.com/` or `prometheus.googleapis.com/`. Google bills Cloud Monitoring API reads by the number of time series returned, so more prefixes can raise your GCP bill."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = alltrue([for prefix in var.additional_metric_prefixes : can(regex("^[a-z0-9.-]+\\.[a-z]+/[A-Za-z0-9_./-]*$", prefix))])
    error_message = "Each additional_metric_prefixes entry must be a metric domain, a slash and an optional path, such as \"apigee.googleapis.com/\" or \"compute.googleapis.com/instance/\"."
  }
}

variable "excluded_metric_prefixes" {
  description = "Built-in metric prefixes to stop collecting, written exactly as in `gcp_metric_prefixes` in `main.tf`, such as `bigquery.googleapis.com/`. Prefixes added in later module versions are still collected."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = length(setsubtract(var.excluded_metric_prefixes, concat(local.gcp_metric_prefixes, local.retired_metric_prefixes))) == 0
    error_message = "Not built-in metric prefixes: ${join(", ", setsubtract(var.excluded_metric_prefixes, concat(local.gcp_metric_prefixes, local.retired_metric_prefixes)))}. Copy them exactly from gcp_metric_prefixes in main.tf, with the trailing slash."
  }

  validation {
    condition     = !var.enable_metrics || length(var.additional_metric_prefixes) > 0 || length(setsubtract(local.gcp_metric_prefixes, var.excluded_metric_prefixes)) > 0
    error_message = "excluded_metric_prefixes leaves no metric to collect. Set enable_metrics = false to turn metrics off."
  }
}

variable "cpu" {
  description = "CPU limit of each collector instance, in cores: 1, 2, 4, 6 or 8. Applies to the logs and metrics services."
  type        = number
  default     = 2
  nullable    = false

  validation {
    condition     = contains([1, 2, 4, 6, 8], var.cpu)
    error_message = "cpu must be 1, 2, 4, 6 or 8. Cloud Run only allows less than 1 with request-based billing, which would pause the collectors."
  }
}

variable "memory" {
  description = "Memory limit of each collector instance, such as `2Gi`. Applies to the logs and metrics services. Cloud Run needs at least 512Mi, 2Gi with 4 CPUs, and 4Gi with 6 or 8 CPUs. The maximum also depends on `cpu` (https://cloud.google.com/run/docs/configuring/services/memory-limits)."
  type        = string
  default     = "2Gi"
  nullable    = false

  validation {
    condition     = can(regex("^[1-9][0-9]*(Mi|Gi)$", var.memory))
    error_message = "memory must be a whole number followed by Mi or Gi, such as 512Mi or 2Gi."
  }

  validation {
    condition     = try(tonumber(regex("^[0-9]+", var.memory)) * (endswith(var.memory, "Gi") ? 1024 : 1) >= lookup({ "4" = 2048, "6" = 4096, "8" = 4096 }, tostring(var.cpu), 0), true)
    error_message = "Cloud Run needs at least 2Gi of memory with 4 CPUs, and at least 4Gi with 6 or 8 CPUs."
  }
}

variable "labels" {
  description = "Labels for the GCP resources that support them: the Cloud Run services and their revisions, the Pub/Sub topic and subscription, and the Secret Manager secrets."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition = alltrue([
      for key, value in var.labels :
      can(regex("^[\\p{Ll}\\p{Lo}][\\p{Ll}\\p{Lo}\\p{N}_-]{0,62}$", key)) && can(regex("^[\\p{Ll}\\p{Lo}\\p{N}_-]{0,63}$", value))
    ])
    error_message = "Label keys must start with a lowercase letter. Keys and values can only have lowercase letters, digits, underscores and dashes, up to 63 characters."
  }
}
