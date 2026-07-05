output "resource_group_name" {
  description = "Name of the resource group holding all resources."
  value       = azurerm_resource_group.this.name
}

output "acr_login_server" {
  description = "Login server of the Azure Container Registry (push the app image here)."
  value       = azurerm_container_registry.this.login_server
}

output "app_instance_1_url" {
  description = "Direct public URL of app-instance-1 (APIM is the intended entry point)."
  value       = "https://${azurerm_container_app.instance_1.ingress[0].fqdn}"
}

output "app_instance_2_url" {
  description = "Direct public URL of app-instance-2 (APIM is the intended entry point)."
  value       = "https://${azurerm_container_app.instance_2.ingress[0].fqdn}"
}

output "apim_gateway_url" {
  description = "Public API Management gateway URL — the intended entry point for all traffic."
  value       = azurerm_api_management.this.gateway_url
}

output "apim_name" {
  description = "Name of the API Management instance."
  value       = azurerm_api_management.this.name
}

output "log_analytics_workspace_name" {
  description = "Name of the Log Analytics workspace collecting container and APIM logs."
  value       = azurerm_log_analytics_workspace.this.name
}

output "application_insights_name" {
  description = "Name of the Application Insights instance receiving APIM diagnostics."
  value       = azurerm_application_insights.this.name
}

output "curl_commands" {
  description = "Ready-to-run curl commands (against APIM) for testing routing and rate limiting."
  value = {
    health_client_a = "curl -s ${azurerm_api_management.this.gateway_url}/health -H 'X-Client-ID: client-a'"
    health_client_b = "curl -s ${azurerm_api_management.this.gateway_url}/health -H 'X-Client-ID: client-b'"
    set_item        = "curl -s -X POST ${azurerm_api_management.this.gateway_url}/items/foo -H 'X-Client-ID: client-a' -H 'Content-Type: application/json' -d '{\"value\":\"hello\"}'"
    get_item        = "curl -s ${azurerm_api_management.this.gateway_url}/items/foo -H 'X-Client-ID: client-a'"
    show_headers    = "curl -i -s ${azurerm_api_management.this.gateway_url}/health -H 'X-Client-ID: client-a'"
    client_rate_429 = "for i in $(seq 1 7); do curl -s -o /dev/null -w '%%{http_code}\\n' ${azurerm_api_management.this.gateway_url}/health -H 'X-Client-ID: client-a'; done"
  }
}
