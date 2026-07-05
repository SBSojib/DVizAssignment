############################################
# Foundation
############################################

resource "azurerm_resource_group" "this" {
  name     = local.resource_group_name
  location = var.location
  tags     = local.common_tags
}

############################################
# Cost guardrail: resource-group budget alert
############################################

# Safety net so the free credit is never silently exceeded. APIM Developer tier
# is the main ongoing cost, so this alerts well before the budget is consumed.
resource "azurerm_consumption_budget_resource_group" "this" {
  name              = "budget-${local.base_name}"
  resource_group_id = azurerm_resource_group.this.id

  amount     = var.monthly_budget_amount
  time_grain = "Monthly"

  time_period {
    start_date = var.budget_start_date
    end_date   = var.budget_end_date
  }

  # Alert once actual spend crosses 20% of the budget.
  notification {
    enabled        = true
    threshold      = 20
    operator       = "GreaterThan"
    threshold_type = "Actual"
    contact_emails = local.budget_emails
  }

  # Alert once actual spend crosses 50% of the budget.
  notification {
    enabled        = true
    threshold      = 50
    operator       = "GreaterThan"
    threshold_type = "Actual"
    contact_emails = local.budget_emails
  }

  # Alert when forecasted spend is projected to reach 100%.
  notification {
    enabled        = true
    threshold      = 100
    operator       = "GreaterThan"
    threshold_type = "Forecasted"
    contact_emails = local.budget_emails
  }
}

############################################
# Observability: Log Analytics + App Insights
############################################

resource "azurerm_log_analytics_workspace" "this" {
  name                = local.log_analytics_name
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = local.common_tags
}

resource "azurerm_application_insights" "this" {
  name                = local.app_insights_name
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  workspace_id        = azurerm_log_analytics_workspace.this.id
  application_type    = "web"
  tags                = local.common_tags
}

############################################
# Azure Container Registry (private, MI pull)
############################################

resource "azurerm_container_registry" "this" {
  name                = local.acr_name
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  sku                 = "Basic"
  # Admin credentials are intentionally disabled; images are pulled with a
  # user-assigned managed identity that holds the AcrPull role.
  admin_enabled = false
  tags          = local.common_tags
}

############################################
# Managed identity + AcrPull for Container Apps
############################################

resource "azurerm_user_assigned_identity" "aca" {
  name                = local.identity_name
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  tags                = local.common_tags
}

resource "azurerm_role_assignment" "acr_pull" {
  scope                = azurerm_container_registry.this.id
  role_definition_name = "AcrPull"
  principal_id         = azurerm_user_assigned_identity.aca.principal_id
}

############################################
# Container Apps environment + two apps
############################################

resource "azurerm_container_app_environment" "this" {
  name                       = local.container_env_name
  location                   = azurerm_resource_group.this.location
  resource_group_name        = azurerm_resource_group.this.name
  log_analytics_workspace_id = azurerm_log_analytics_workspace.this.id
  tags                       = local.common_tags
}

resource "azurerm_container_app" "instance_1" {
  name                         = local.app_instance_1_name
  resource_group_name          = azurerm_resource_group.this.name
  container_app_environment_id = azurerm_container_app_environment.this.id
  revision_mode                = "Single"
  tags                         = local.common_tags

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.aca.id]
  }

  registry {
    server   = azurerm_container_registry.this.login_server
    identity = azurerm_user_assigned_identity.aca.id
  }

  # Public ingress is enabled for demo reliability. APIM is the intended public
  # entry point; in production these apps should use internal ingress with a
  # VNet-integrated environment (see README).
  ingress {
    external_enabled = true
    target_port      = var.app_port
    transport        = "auto"

    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }

  template {
    min_replicas = var.min_replicas
    max_replicas = var.max_replicas

    container {
      name   = "app"
      image  = "${azurerm_container_registry.this.login_server}/${local.app_image_repository}:${var.image_tag}"
      cpu    = var.app_cpu
      memory = var.app_memory

      env {
        name  = "INSTANCE_ID"
        value = "instance-1"
      }
      env {
        name  = "PORT"
        value = tostring(var.app_port)
      }
    }
  }

  depends_on = [azurerm_role_assignment.acr_pull]
}

resource "azurerm_container_app" "instance_2" {
  name                         = local.app_instance_2_name
  resource_group_name          = azurerm_resource_group.this.name
  container_app_environment_id = azurerm_container_app_environment.this.id
  revision_mode                = "Single"
  tags                         = local.common_tags

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.aca.id]
  }

  registry {
    server   = azurerm_container_registry.this.login_server
    identity = azurerm_user_assigned_identity.aca.id
  }

  ingress {
    external_enabled = true
    target_port      = var.app_port
    transport        = "auto"

    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }

  template {
    min_replicas = var.min_replicas
    max_replicas = var.max_replicas

    container {
      name   = "app"
      image  = "${azurerm_container_registry.this.login_server}/${local.app_image_repository}:${var.image_tag}"
      cpu    = var.app_cpu
      memory = var.app_memory

      env {
        name  = "INSTANCE_ID"
        value = "instance-2"
      }
      env {
        name  = "PORT"
        value = tostring(var.app_port)
      }
    }
  }

  depends_on = [azurerm_role_assignment.acr_pull]
}

############################################
# API Management (managed gateway)
############################################

resource "azurerm_api_management" "this" {
  name                = local.apim_name
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  publisher_name      = var.apim_publisher_name
  publisher_email     = var.apim_publisher_email
  sku_name            = var.apim_sku_name
  tags                = local.common_tags
}

resource "azurerm_api_management_api" "this" {
  name                  = "dviz-api"
  resource_group_name   = azurerm_resource_group.this.name
  api_management_name   = azurerm_api_management.this.name
  revision              = "1"
  display_name          = "Dviz FastAPI API"
  path                  = ""
  protocols             = ["https"]
  subscription_required = false
}

############################################
# APIM backends -> each Container App
############################################

resource "azurerm_api_management_backend" "instance_1" {
  name                = local.backend_instance_1_id
  resource_group_name = azurerm_resource_group.this.name
  api_management_name = azurerm_api_management.this.name
  protocol            = "http"
  url                 = "https://${azurerm_container_app.instance_1.ingress[0].fqdn}"
}

resource "azurerm_api_management_backend" "instance_2" {
  name                = local.backend_instance_2_id
  resource_group_name = azurerm_resource_group.this.name
  api_management_name = azurerm_api_management.this.name
  protocol            = "http"
  url                 = "https://${azurerm_container_app.instance_2.ingress[0].fqdn}"
}

############################################
# APIM operations
############################################

resource "azurerm_api_management_api_operation" "health" {
  operation_id        = "get-health"
  api_name            = azurerm_api_management_api.this.name
  api_management_name = azurerm_api_management.this.name
  resource_group_name = azurerm_resource_group.this.name
  display_name        = "Health"
  method              = "GET"
  url_template        = "/health"
}

resource "azurerm_api_management_api_operation" "get_item" {
  operation_id        = "get-item"
  api_name            = azurerm_api_management_api.this.name
  api_management_name = azurerm_api_management.this.name
  resource_group_name = azurerm_resource_group.this.name
  display_name        = "Get item"
  method              = "GET"
  url_template        = "/items/{key}"

  template_parameter {
    name     = "key"
    type     = "string"
    required = true
  }
}

resource "azurerm_api_management_api_operation" "set_item" {
  operation_id        = "set-item"
  api_name            = azurerm_api_management_api.this.name
  api_management_name = azurerm_api_management.this.name
  resource_group_name = azurerm_resource_group.this.name
  display_name        = "Set item"
  method              = "POST"
  url_template        = "/items/{key}"

  template_parameter {
    name     = "key"
    type     = "string"
    required = true
  }
}

############################################
# APIM API-level policy (routing, rate limits, 429)
############################################

resource "azurerm_api_management_api_policy" "this" {
  api_name            = azurerm_api_management_api.this.name
  api_management_name = azurerm_api_management.this.name
  resource_group_name = azurerm_resource_group.this.name

  xml_content = templatefile("${path.module}/apim-policy.xml.tftpl", {
    backend_instance_1_id = local.backend_instance_1_id
    backend_instance_2_id = local.backend_instance_2_id
  })

  depends_on = [
    azurerm_api_management_backend.instance_1,
    azurerm_api_management_backend.instance_2,
    azurerm_api_management_api_operation.health,
    azurerm_api_management_api_operation.get_item,
    azurerm_api_management_api_operation.set_item,
  ]
}

############################################
# APIM diagnostics -> Application Insights
############################################

resource "azurerm_api_management_logger" "appinsights" {
  name                = "appinsights-logger"
  api_management_name = azurerm_api_management.this.name
  resource_group_name = azurerm_resource_group.this.name
  resource_id         = azurerm_application_insights.this.id

  application_insights {
    instrumentation_key = azurerm_application_insights.this.instrumentation_key
  }
}

resource "azurerm_api_management_diagnostic" "appinsights" {
  identifier               = "applicationinsights"
  resource_group_name      = azurerm_resource_group.this.name
  api_management_name      = azurerm_api_management.this.name
  api_management_logger_id = azurerm_api_management_logger.appinsights.id

  sampling_percentage       = 100
  always_log_errors         = true
  log_client_ip             = true
  verbosity                 = "information"
  http_correlation_protocol = "W3C"

  frontend_request {
    body_bytes = 1024
  }
  frontend_response {
    body_bytes = 1024
  }
  backend_request {
    body_bytes = 1024
  }
  backend_response {
    body_bytes = 1024
  }
}
