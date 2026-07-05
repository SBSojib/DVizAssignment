variable "project_name" {
  description = "Short project name used as a prefix for resource names."
  type        = string
  default     = "dviz-assignment"
}

variable "environment" {
  description = "Deployment environment label (e.g. dev, test, prod)."
  type        = string
  default     = "dev"
}

variable "location" {
  description = "Azure region for all resources."
  type        = string
  default     = "southeastasia"
}

variable "image_tag" {
  description = "Tag of the dviz-fastapi-app image in ACR to deploy (e.g. v1). The image must be pushed to ACR before terraform apply."
  type        = string
  default     = "v1"
}

variable "apim_sku_name" {
  description = "API Management SKU. Developer_1 is required for the custom-key rate limiting used here; Consumption does not support rate-limit-by-key with these semantics."
  type        = string
  default     = "Developer_1"
}

variable "apim_publisher_name" {
  description = "Publisher name shown in the API Management instance (required by Azure)."
  type        = string
  default     = "Dviz Assignment"
}

variable "apim_publisher_email" {
  description = "Publisher email for the API Management instance (required by Azure)."
  type        = string
  default     = "admin@example.com"
}

variable "app_port" {
  description = "Port the FastAPI app listens on and the Container App exposes."
  type        = number
  default     = 8000
}

variable "min_replicas" {
  description = "Minimum Container App replicas. Kept at 1 so each app is exactly one container ('one container per client')."
  type        = number
  default     = 1
}

variable "max_replicas" {
  description = "Maximum Container App replicas. Kept at 1 so the single-container-per-client assumption holds."
  type        = number
  default     = 1
}

variable "app_cpu" {
  description = "vCPU allocated to each app container."
  type        = number
  default     = 0.25
}

variable "app_memory" {
  description = "Memory allocated to each app container."
  type        = string
  default     = "0.5Gi"
}

variable "tags" {
  description = "Tags applied to all resources."
  type        = map(string)
  default     = {}
}

variable "monthly_budget_amount" {
  description = "Monthly cost budget (in the subscription's billing currency) for this resource group. Notifications fire at 20% and 50% actual spend and 100% forecasted spend so you never silently exceed the free credit."
  type        = number
  default     = 60
}

variable "budget_contact_emails" {
  description = "Email addresses that receive budget alerts. If empty, falls back to apim_publisher_email. Set at least one real inbox to actually receive alerts."
  type        = list(string)
  default     = []
}

variable "budget_start_date" {
  description = "Budget start date (must be the first day of a month, RFC3339). Defaults to the first of the current month at authoring time."
  type        = string
  default     = "2026-07-01T00:00:00Z"
}

variable "budget_end_date" {
  description = "Budget end date (RFC3339, must be after start_date)."
  type        = string
  default     = "2035-12-01T00:00:00Z"
}
