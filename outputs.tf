# -----------------------------------------------------------------------------
# Outputs
# -----------------------------------------------------------------------------

output "resource_group_name" {
  description = "Resource group containing all demo resources"
  value       = azurerm_resource_group.main.name
}

output "apim_gateway_url" {
  description = "APIM gateway base URL — use this as your OpenAI endpoint"
  value       = azurerm_api_management.main.gateway_url
}

output "apim_developer_portal_url" {
  description = "APIM developer portal URL — teams self-service here"
  value       = azurerm_api_management.main.developer_portal_url
}

output "apim_name" {
  description = "APIM instance name"
  value       = azurerm_api_management.main.name
}

output "aoai_primary_endpoint" {
  description = "Azure OpenAI primary backend endpoint"
  value       = azurerm_cognitive_account.aoai_primary.endpoint
}

output "aoai_secondary_endpoint" {
  description = "Azure OpenAI secondary backend endpoint (West US)"
  value       = azurerm_cognitive_account.aoai_secondary.endpoint
}

output "appinsights_connection_string" {
  description = "Application Insights connection string for observability queries"
  value       = azurerm_application_insights.main.connection_string
  sensitive   = true
}

output "managed_identity_client_id" {
  description = "Client ID of the managed identity used by APIM"
  value       = azurerm_user_assigned_identity.apim.client_id
}

output "chat_completions_url" {
  description = "Full URL for chat completions API through the gateway"
  value       = "${azurerm_api_management.main.gateway_url}/openai/deployments/gpt-5-mini/chat/completions?api-version=2024-12-01-preview"
}

output "team_alpha_subscription_primary_key" {
  description = "Primary key for Team Alpha subscription (null when create_poc_subscriptions=false)"
  value       = try(azurerm_api_management_subscription.team_alpha[0].primary_key, null)
  sensitive   = true
}

output "team_beta_subscription_primary_key" {
  description = "Primary key for Team Beta subscription (null when create_poc_subscriptions=false)"
  value       = try(azurerm_api_management_subscription.team_beta[0].primary_key, null)
  sensitive   = true
}

output "redis_endpoint" {
  description = "Redis Enterprise endpoint for semantic caching"
  value       = "${local.redis_hostname}:10000"
}

output "chat_app_url" {
  description = "Chat demo app URL (null when deploy_chat_app=false)"
  value       = var.deploy_chat_app ? "https://${azurerm_container_app.chat[0].ingress[0].fqdn}" : null
}

output "acr_login_server" {
  description = "Container Registry login server (null when deploy_chat_app=false)"
  value       = var.deploy_chat_app ? azurerm_container_registry.acr[0].login_server : null
}

output "dev_portal_url" {
  description = "AI Gateway Dev Portal URL (null when deploy_dev_portal=false)"
  value       = var.deploy_dev_portal ? "https://${azurerm_static_web_app.dev_portal[0].default_host_name}" : null
}

output "dev_portal_deployment_token" {
  description = "Static Web App deployment token for CI/CD (null when deploy_dev_portal=false)"
  value       = var.deploy_dev_portal ? azurerm_static_web_app.dev_portal[0].api_key : null
  sensitive   = true
}
