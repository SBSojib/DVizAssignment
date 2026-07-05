resource "random_string" "suffix" {
  length  = 4
  lower   = true
  upper   = false
  numeric = true
  special = false
}

locals {
  # Sanitized base name, e.g. "dviz-assignment-dev".
  base_name = lower("${var.project_name}-${var.environment}")

  # Short suffix keeps names unique across repeated deploys in a subscription.
  suffix = random_string.suffix.result

  resource_group_name = "rg-${local.base_name}-${local.suffix}"
  log_analytics_name  = "log-${local.base_name}-${local.suffix}"
  app_insights_name   = "appi-${local.base_name}-${local.suffix}"
  container_env_name  = "cae-${local.base_name}-${local.suffix}"
  identity_name       = "id-${local.base_name}-${local.suffix}"
  apim_name           = "apim-${local.base_name}-${local.suffix}"

  app_instance_1_name = "ca-${local.base_name}-app1"
  app_instance_2_name = "ca-${local.base_name}-app2"

  # ACR name must be globally unique, alphanumeric only, 5-50 chars.
  acr_name = substr(replace("acr${local.base_name}${local.suffix}", "-", ""), 0, 50)

  # Repository name for the FastAPI app image inside ACR.
  app_image_repository = "dviz-fastapi-app"

  # Named backends registered in APIM; referenced from the policy via backend-id.
  backend_instance_1_id = "app-instance-1"
  backend_instance_2_id = "app-instance-2"

  # Budget alert recipients: explicit list if provided, else the APIM publisher
  # email so the notification block always has at least one contact.
  budget_emails = length(var.budget_contact_emails) > 0 ? var.budget_contact_emails : [var.apim_publisher_email]

  common_tags = merge(
    {
      project     = var.project_name
      environment = var.environment
      managed_by  = "terraform"
    },
    var.tags,
  )
}
