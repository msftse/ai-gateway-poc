# ============================================================================
# Azure AI Gateway Demo — Main Infrastructure
# ============================================================================
# Deploys: APIM (Standard v2), 2× Microsoft Foundry (AIServices),
#          Azure Managed Redis, Application Insights, Content Safety,
#          User-Assigned Managed Identity
# Regions: swedencentral (primary), westus (secondary/failover)
# Models:  gpt-5-mini (primary), gpt-5-nano (fallback), text-embedding-3-large
# ============================================================================

locals {
  prefix = "${var.project_name}-${var.environment}"
  # Redis Enterprise names must be alphanumeric only (no hyphens)
  redis_name = "${var.project_name}${var.environment}redis"
  default_tags = merge(var.tags, {
    project         = "ai-gateway-demo"
    environment     = var.environment
    managed_by      = "terraform"
    SecurityControl = "Ignore"
  })
}

# ---------------------------------------------------------------------------
# Resource Group
# ---------------------------------------------------------------------------
resource "azurerm_resource_group" "main" {
  name     = var.resource_group_name
  location = var.location
  tags     = local.default_tags
}

# ---------------------------------------------------------------------------
# User-Assigned Managed Identity
# (APIM uses this to call Azure OpenAI — zero API keys)
# ---------------------------------------------------------------------------
resource "azurerm_user_assigned_identity" "apim" {
  name                = "${local.prefix}-id"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  tags                = local.default_tags
}

# ---------------------------------------------------------------------------
# Microsoft Foundry — Backend 1 (Primary)
# Uses kind="AIServices" for access to OpenAI + third-party models via Foundry
# ---------------------------------------------------------------------------
resource "azurerm_cognitive_account" "aoai_primary" {
  name                          = "${local.prefix}-aoai-primary"
  resource_group_name           = azurerm_resource_group.main.name
  location                      = azurerm_resource_group.main.location
  kind                          = "AIServices"
  sku_name                      = "S0"
  custom_subdomain_name         = "${local.prefix}-aoai-primary"
  public_network_access_enabled = true
  tags                          = local.default_tags
}

resource "azurerm_cognitive_deployment" "primary_model" {
  name                 = var.primary_model.deployment_name
  cognitive_account_id = azurerm_cognitive_account.aoai_primary.id

  model {
    format  = "OpenAI"
    name    = var.primary_model.model_name
    version = var.primary_model.model_version
  }

  sku {
    name     = "GlobalStandard"
    capacity = var.primary_model.capacity
  }
}

resource "azurerm_cognitive_deployment" "primary_fallback" {
  name                 = var.fallback_model.deployment_name
  cognitive_account_id = azurerm_cognitive_account.aoai_primary.id

  model {
    format  = "OpenAI"
    name    = var.fallback_model.model_name
    version = var.fallback_model.model_version
  }

  sku {
    name     = "GlobalStandard"
    capacity = var.fallback_model.capacity
  }

  depends_on = [azurerm_cognitive_deployment.primary_model]
}

resource "azurerm_cognitive_deployment" "embedding" {
  name                 = var.embedding_model.deployment_name
  cognitive_account_id = azurerm_cognitive_account.aoai_primary.id

  model {
    format  = "OpenAI"
    name    = var.embedding_model.model_name
    version = var.embedding_model.model_version
  }

  sku {
    name     = "GlobalStandard"
    capacity = var.embedding_model.capacity
  }

  depends_on = [azurerm_cognitive_deployment.primary_fallback]
}

# ---------------------------------------------------------------------------
# Microsoft Foundry — Backend 2 (Secondary — different region for failover visibility)
# ---------------------------------------------------------------------------
resource "azurerm_cognitive_account" "aoai_secondary" {
  name                          = "${var.project_name}-${var.environment}-aoai-westus"
  resource_group_name           = azurerm_resource_group.main.name
  location                      = "westus"
  kind                          = "AIServices"
  sku_name                      = "S0"
  custom_subdomain_name         = "${var.project_name}-${var.environment}-aoai-westus"
  public_network_access_enabled = true
  tags                          = local.default_tags
}

resource "azurerm_cognitive_deployment" "secondary_model" {
  name                 = var.primary_model.deployment_name
  cognitive_account_id = azurerm_cognitive_account.aoai_secondary.id

  model {
    format  = "OpenAI"
    name    = var.primary_model.model_name
    version = var.primary_model.model_version
  }

  sku {
    name     = "GlobalStandard"
    capacity = var.primary_model.capacity
  }
}

# ---------------------------------------------------------------------------
# RBAC — Grant Managed Identity "Cognitive Services OpenAI User" on both AOAI
# ---------------------------------------------------------------------------
resource "azurerm_role_assignment" "apim_aoai_primary" {
  scope                = azurerm_cognitive_account.aoai_primary.id
  role_definition_name = "Cognitive Services OpenAI User"
  principal_id         = azurerm_user_assigned_identity.apim.principal_id
}

resource "azurerm_role_assignment" "apim_aoai_secondary" {
  scope                = azurerm_cognitive_account.aoai_secondary.id
  role_definition_name = "Cognitive Services OpenAI User"
  principal_id         = azurerm_user_assigned_identity.apim.principal_id
}

resource "azurerm_role_assignment" "apim_content_safety" {
  scope                = azurerm_cognitive_account.content_safety.id
  role_definition_name = "Cognitive Services User"
  principal_id         = azurerm_user_assigned_identity.apim.principal_id
}

# --- RBAC for System-Assigned Identity (used by llm-content-safety and semantic cache policies) ---
resource "azurerm_role_assignment" "apim_system_aoai_primary" {
  scope                = azurerm_cognitive_account.aoai_primary.id
  role_definition_name = "Cognitive Services OpenAI User"
  principal_id         = azurerm_api_management.main.identity[0].principal_id
}

resource "azurerm_role_assignment" "apim_system_aoai_secondary" {
  scope                = azurerm_cognitive_account.aoai_secondary.id
  role_definition_name = "Cognitive Services OpenAI User"
  principal_id         = azurerm_api_management.main.identity[0].principal_id
}

resource "azurerm_role_assignment" "apim_system_content_safety" {
  scope                = azurerm_cognitive_account.content_safety.id
  role_definition_name = "Cognitive Services User"
  principal_id         = azurerm_api_management.main.identity[0].principal_id
}

# ---------------------------------------------------------------------------
# Log Analytics + Application Insights  (Observability)
# ---------------------------------------------------------------------------
resource "azurerm_log_analytics_workspace" "main" {
  name                = "${local.prefix}-law"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = local.default_tags
}

resource "azurerm_application_insights" "main" {
  name                = "${local.prefix}-ai"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  workspace_id        = azurerm_log_analytics_workspace.main.id
  application_type    = "web"
  tags                = local.default_tags
}

# ---------------------------------------------------------------------------
# Azure AI Content Safety
# ---------------------------------------------------------------------------
resource "azurerm_cognitive_account" "content_safety" {
  name                          = "${local.prefix}-contentsafety"
  resource_group_name           = azurerm_resource_group.main.name
  location                      = azurerm_resource_group.main.location
  kind                          = "ContentSafety"
  sku_name                      = "S0"
  custom_subdomain_name         = "${local.prefix}-contentsafety"
  public_network_access_enabled = true
  tags                          = local.default_tags
}

# ---------------------------------------------------------------------------
# Azure Managed Redis  (Semantic Caching)
# ---------------------------------------------------------------------------
# Uses azapi instead of azurerm because the azurerm provider does not yet
# support Azure Managed Redis Enterprise with the RediSearch module required
# for vector similarity search (semantic caching).
# ---------------------------------------------------------------------------
resource "azapi_resource" "redis" {
  type      = "Microsoft.Cache/redisEnterprise@2024-09-01-preview"
  name      = local.redis_name
  location  = azurerm_resource_group.main.location
  parent_id = azurerm_resource_group.main.id
  tags      = local.default_tags

  body = {
    sku = {
      name = var.redis_sku
    }
    properties = {
      minimumTlsVersion = "1.2"
    }
  }
}

resource "azapi_resource" "redis_db" {
  type      = "Microsoft.Cache/redisEnterprise/databases@2024-09-01-preview"
  name      = "default"
  parent_id = azapi_resource.redis.id

  body = {
    properties = {
      clientProtocol   = "Encrypted"
      evictionPolicy   = "NoEviction"
      clusteringPolicy = "EnterpriseCluster"
      modules = [
        { name = "RediSearch" }
      ]
    }
  }
}

# ---------------------------------------------------------------------------
# API Management  (Standard v2 — AI Gateway)
# ---------------------------------------------------------------------------
resource "azurerm_api_management" "main" {
  name                = "${local.prefix}-apim"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  publisher_name      = var.apim_publisher_name
  publisher_email     = var.apim_publisher_email
  sku_name            = "${var.apim_sku}_1"

  identity {
    type         = "SystemAssigned, UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.apim.id]
  }

  tags = local.default_tags
}

# --- APIM Logger (Application Insights) ---
resource "azurerm_api_management_logger" "appinsights" {
  name                = "appinsights-logger"
  api_management_name = azurerm_api_management.main.name
  resource_group_name = azurerm_resource_group.main.name
  resource_id         = azurerm_application_insights.main.id

  application_insights {
    instrumentation_key = azurerm_application_insights.main.instrumentation_key
  }
}

# --- APIM Diagnostic Setting (Built-in LLM Logging) ---
# Enables Azure Monitor logging of gateway requests and LLM token usage.
# Required for the AI Gateway Dev Portal dashboard to show data.
# Tables: ApiManagementGatewayLogs + ApiManagementGatewayLlmLog
resource "azurerm_monitor_diagnostic_setting" "apim_llm_logs" {
  name                           = "gateway-logs"
  target_resource_id             = azurerm_api_management.main.id
  log_analytics_workspace_id     = azurerm_log_analytics_workspace.main.id
  log_analytics_destination_type = "Dedicated"

  enabled_log {
    category = "GatewayLogs"
  }

  enabled_log {
    category = "GatewayLlmLogs"
  }

  metric {
    category = "AllMetrics"
    enabled  = false
  }
}

# --- APIM Named Values (used by policies) ---
resource "azurerm_api_management_named_value" "aoai_primary_endpoint" {
  name                = "aoai-primary-endpoint"
  api_management_name = azurerm_api_management.main.name
  resource_group_name = azurerm_resource_group.main.name
  display_name        = "aoai-primary-endpoint"
  value               = azurerm_cognitive_account.aoai_primary.endpoint
}

resource "azurerm_api_management_named_value" "aoai_secondary_endpoint" {
  name                = "aoai-secondary-endpoint"
  api_management_name = azurerm_api_management.main.name
  resource_group_name = azurerm_resource_group.main.name
  display_name        = "aoai-secondary-endpoint"
  value               = azurerm_cognitive_account.aoai_secondary.endpoint
}

resource "azurerm_api_management_named_value" "content_safety_endpoint" {
  name                = "content-safety-endpoint"
  api_management_name = azurerm_api_management.main.name
  resource_group_name = azurerm_resource_group.main.name
  display_name        = "content-safety-endpoint"
  value               = azurerm_cognitive_account.content_safety.endpoint
}

resource "azurerm_api_management_named_value" "managed_identity_client_id" {
  name                = "managed-identity-client-id"
  api_management_name = azurerm_api_management.main.name
  resource_group_name = azurerm_resource_group.main.name
  display_name        = "managed-identity-client-id"
  value               = azurerm_user_assigned_identity.apim.client_id
}

# --- APIM Backends (via azapi — needed for circuit breaker support) ---
# The azurerm provider's azurerm_api_management_backend resource does not
# support circuit breaker configuration. We use azapi to call the ARM REST
# API directly (api-version 2024-05-01) which exposes the circuitBreaker
# property. Circuit breakers trip after 3 errors in 10 seconds and divert
# traffic for 30 seconds, honoring Retry-After headers from the backend.
# ---------------------------------------------------------------------------
resource "azapi_resource" "aoai_backend_primary" {
  type      = "Microsoft.ApiManagement/service/backends@2024-05-01"
  name      = "aoai-backend-primary"
  parent_id = azurerm_api_management.main.id

  body = {
    properties = {
      url         = "${azurerm_cognitive_account.aoai_primary.endpoint}openai"
      protocol    = "http"
      description = "Azure OpenAI Primary Backend"
      type        = "Single"
      tls = {
        validateCertificateChain = true
        validateCertificateName  = true
      }
      circuitBreaker = {
        rules = [
          {
            name = "aoai-breaker-rule"
            failureCondition = {
              count    = 3
              interval = "PT10S"
              statusCodeRanges = [
                { min = 429, max = 429 },
                { min = 500, max = 503 }
              ]
            }
            tripDuration     = "PT30S"
            acceptRetryAfter = true
          }
        ]
      }
    }
  }
}

resource "azapi_resource" "aoai_backend_secondary" {
  type      = "Microsoft.ApiManagement/service/backends@2024-05-01"
  name      = "aoai-backend-secondary"
  parent_id = azurerm_api_management.main.id

  body = {
    properties = {
      url         = "${azurerm_cognitive_account.aoai_secondary.endpoint}openai"
      protocol    = "http"
      description = "Azure OpenAI Secondary Backend (West US)"
      type        = "Single"
      tls = {
        validateCertificateChain = true
        validateCertificateName  = true
      }
      circuitBreaker = {
        rules = [
          {
            name = "aoai-breaker-rule"
            failureCondition = {
              count    = 3
              interval = "PT10S"
              statusCodeRanges = [
                { min = 429, max = 429 },
                { min = 500, max = 503 }
              ]
            }
            tripDuration     = "PT30S"
            acceptRetryAfter = true
          }
        ]
      }
    }
  }
}

# --- APIM Backend Pool (Load Balanced) ---
# The pool itself must NOT have circuitBreaker — circuit breakers are
# configured on individual Single-type backends above. The pool uses
# priority routing: primary (priority 1) handles all traffic until it
# trips, then secondary (priority 2) takes over automatically.
# ---------------------------------------------------------------------------
resource "azapi_resource" "backend_pool" {
  type      = "Microsoft.ApiManagement/service/backends@2024-05-01"
  name      = "aoai-backend-pool"
  parent_id = azurerm_api_management.main.id

  body = {
    properties = {
      type        = "Pool"
      description = "Load-balanced pool across two Azure OpenAI backends with priority routing"
      pool = {
        services = [
          {
            id       = azapi_resource.aoai_backend_primary.id
            priority = 1
            weight   = 1
          },
          {
            id       = azapi_resource.aoai_backend_secondary.id
            priority = 2
            weight   = 1
          }
        ]
      }
    }
  }

  depends_on = [
    azapi_resource.aoai_backend_primary,
    azapi_resource.aoai_backend_secondary
  ]
}

# --- APIM Embeddings Backend (for semantic caching) ---
# Uses azapi because the backend needs managedIdentity credentials and a URL
# pointing directly to the embeddings deployment. The azurerm provider's
# azurerm_api_management_backend does not support managedIdentity credentials.
# ---------------------------------------------------------------------------
resource "azapi_resource" "aoai_embeddings_backend" {
  type      = "Microsoft.ApiManagement/service/backends@2024-06-01-preview"
  name      = "aoai-backend-embeddings"
  parent_id = azurerm_api_management.main.id

  schema_validation_enabled = false

  body = {
    properties = {
      description = "Embeddings backend for semantic caching"
      url         = "${azurerm_cognitive_account.aoai_primary.endpoint}openai/deployments/${var.embedding_model.deployment_name}/embeddings"
      protocol    = "http"
      tls = {
        validateCertificateChain = true
        validateCertificateName  = true
      }
      credentials = {
        managedIdentity = {
          resource = "https://cognitiveservices.azure.com"
        }
      }
    }
  }

  lifecycle {
    ignore_changes = [body]
  }
}

# --- APIM Content Safety Backend (needs system-assigned managed identity auth) ---
# Uses azapi because the backend needs managedIdentity credentials in a format
# that azurerm_api_management_backend does not support (managedIdentity.resource
# instead of authorization.scheme). This matches the format used by the official
# Azure AI Gateway labs.
#
# lifecycle.ignore_changes: After initial creation, APIM may normalize the body
# JSON (reordering keys, adding defaults). Without ignore_changes, Terraform
# would detect drift and attempt an update on every plan, even when nothing
# has actually changed. This is safe because the content safety endpoint URL
# does not change after deployment.
# ---------------------------------------------------------------------------
resource "azapi_resource" "content_safety_backend" {
  type      = "Microsoft.ApiManagement/service/backends@2024-06-01-preview"
  name      = "content-safety-backend"
  parent_id = azurerm_api_management.main.id

  schema_validation_enabled = false

  body = {
    properties = {
      description = "Content Safety Backend"
      url         = "https://${local.prefix}-contentsafety.cognitiveservices.azure.com"
      protocol    = "http"
      credentials = {
        managedIdentity = {
          resource = "https://cognitiveservices.azure.com"
        }
      }
    }
  }

  lifecycle {
    ignore_changes = [body]
  }
}

# --- APIM Products (Team-based access control) ---
resource "azurerm_api_management_product" "ai_standard" {
  product_id            = "ai-standard"
  api_management_name   = azurerm_api_management.main.name
  resource_group_name   = azurerm_resource_group.main.name
  display_name          = "AI Standard"
  description           = "Standard AI API access — 10K TPM per subscription"
  subscription_required = true
  approval_required     = true
  subscriptions_limit   = 10
  published             = true
}

resource "azurerm_api_management_product" "ai_premium" {
  product_id            = "ai-premium"
  api_management_name   = azurerm_api_management.main.name
  resource_group_name   = azurerm_resource_group.main.name
  display_name          = "AI Premium"
  description           = "Premium AI API access — 20K TPM per subscription"
  subscription_required = true
  approval_required     = true
  subscriptions_limit   = 10
  published             = true
}

# --- APIM API (OpenAI-compatible Chat Completions) ---
resource "azurerm_api_management_api" "openai" {
  name                  = "azure-openai"
  api_management_name   = azurerm_api_management.main.name
  resource_group_name   = azurerm_resource_group.main.name
  revision              = "1"
  display_name          = "Azure OpenAI Service API"
  path                  = "openai"
  protocols             = ["https"]
  subscription_required = true
  service_url           = "${azurerm_cognitive_account.aoai_primary.endpoint}openai"

  subscription_key_parameter_names {
    header = "api-key"
    query  = "api-key"
  }
}

resource "azurerm_api_management_api_operation" "chat_completions" {
  operation_id        = "chat-completions"
  api_name            = azurerm_api_management_api.openai.name
  api_management_name = azurerm_api_management.main.name
  resource_group_name = azurerm_resource_group.main.name
  display_name        = "Creates a completion for the chat message"
  method              = "POST"
  url_template        = "/deployments/{deployment-id}/chat/completions"
  description         = "Creates a model response for the given chat conversation."

  template_parameter {
    name     = "deployment-id"
    required = true
    type     = "string"
  }

  request {
    query_parameter {
      name     = "api-version"
      required = true
      type     = "string"
    }
  }
}

# Link API to products
resource "azurerm_api_management_product_api" "standard" {
  api_name            = azurerm_api_management_api.openai.name
  product_id          = azurerm_api_management_product.ai_standard.product_id
  api_management_name = azurerm_api_management.main.name
  resource_group_name = azurerm_resource_group.main.name
}

resource "azurerm_api_management_product_api" "premium" {
  api_name            = azurerm_api_management_api.openai.name
  product_id          = azurerm_api_management_product.ai_premium.product_id
  api_management_name = azurerm_api_management.main.name
  resource_group_name = azurerm_resource_group.main.name
}

resource "azurerm_api_management_subscription" "team_alpha" {
  count = var.create_poc_subscriptions ? 1 : 0

  subscription_id     = var.team_alpha_subscription_id
  display_name        = var.team_alpha_display_name
  api_management_name = azurerm_api_management.main.name
  resource_group_name = azurerm_resource_group.main.name
  product_id          = azurerm_api_management_product.ai_standard.id
  state               = "active"
  allow_tracing       = false
}

resource "azurerm_api_management_subscription" "team_beta" {
  count = var.create_poc_subscriptions ? 1 : 0

  subscription_id     = var.team_beta_subscription_id
  display_name        = var.team_beta_display_name
  api_management_name = azurerm_api_management.main.name
  resource_group_name = azurerm_resource_group.main.name
  product_id          = azurerm_api_management_product.ai_premium.id
  state               = "active"
  allow_tracing       = false
}

# --- APIM External Cache (Redis for semantic caching) ---
# Retrieves the Redis access key and configures APIM to use Redis Enterprise
# as the external cache for llm-semantic-cache-lookup/store policies.
# ---------------------------------------------------------------------------
data "azapi_resource_action" "redis_keys" {
  type                   = "Microsoft.Cache/redisEnterprise/databases@2024-09-01-preview"
  resource_id            = azapi_resource.redis_db.id
  action                 = "listKeys"
  response_export_values = ["primaryKey"]
}

locals {
  redis_hostname          = "${local.redis_name}.${var.location}.redis.azure.net"
  redis_connection_string = "${local.redis_hostname}:10000,password=${data.azapi_resource_action.redis_keys.output.primaryKey},ssl=True,abortConnect=False"
}

resource "azurerm_api_management_redis_cache" "semantic_cache" {
  name              = "default"
  api_management_id = azurerm_api_management.main.id
  connection_string = local.redis_connection_string
  description       = "Azure Managed Redis for semantic caching"
  cache_location    = "default"
}

resource "azurerm_api_management_redis_cache" "semantic_cache_region" {
  name              = var.location
  api_management_id = azurerm_api_management.main.id
  connection_string = local.redis_connection_string
  description       = "Azure Managed Redis - ${var.location}"
  cache_location    = var.location
}

# --- APIM API Policy (combined — references policies/policy-all-capabilities.xml) ---
resource "azurerm_api_management_api_policy" "openai_policy" {
  api_name            = azurerm_api_management_api.openai.name
  api_management_name = azurerm_api_management.main.name
  resource_group_name = azurerm_resource_group.main.name
  xml_content         = file("${path.module}/policies/policy-all-capabilities.xml")

  depends_on = [
    azapi_resource.backend_pool,
    azapi_resource.aoai_embeddings_backend,
    azapi_resource.content_safety_backend,
    azurerm_api_management_named_value.managed_identity_client_id,
    azurerm_api_management_redis_cache.semantic_cache,
  ]
}

# --- APIM Diagnostic (log to Application Insights) ---
resource "azurerm_api_management_api_diagnostic" "openai_appinsights" {
  identifier               = "applicationinsights"
  api_name                 = azurerm_api_management_api.openai.name
  api_management_name      = azurerm_api_management.main.name
  resource_group_name      = azurerm_resource_group.main.name
  api_management_logger_id = azurerm_api_management_logger.appinsights.id

  sampling_percentage = 100

  always_log_errors         = true
  log_client_ip             = true
  http_correlation_protocol = "W3C"
  verbosity                 = "information"

  frontend_request {
    body_bytes = 1024
    headers_to_log = [
      "x-team-id",
      "x-request-id",
    ]
  }

  frontend_response {
    body_bytes = 1024
    headers_to_log = [
      "x-ms-region",
      "x-ratelimit-remaining-tokens",
    ]
  }

  backend_request {
    body_bytes = 0
    headers_to_log = [
      "Authorization",
    ]
  }

  backend_response {
    body_bytes = 1024
    headers_to_log = [
      "x-ratelimit-remaining-tokens",
      "x-ratelimit-remaining-requests",
      "Retry-After",
    ]
  }
}

# ===========================================================================
# Azure Container Registry + Container App  (Chat Demo UI)
# ===========================================================================
# Deploys a simple chat web app as an Azure Container App that connects to
# the AI Gateway. The image is built and pushed separately via:
#   az acr build -r <acr-name> -t chat:latest ./chat
# ===========================================================================

resource "azurerm_container_registry" "acr" {
  count = var.deploy_chat_app ? 1 : 0

  name                = "${var.project_name}${var.environment}acr"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  sku                 = "Basic"
  admin_enabled       = true
  tags                = local.default_tags
}

resource "azurerm_container_app_environment" "chat" {
  count = var.deploy_chat_app ? 1 : 0

  name                       = "${local.prefix}-chat-env"
  resource_group_name        = azurerm_resource_group.main.name
  location                   = azurerm_resource_group.main.location
  log_analytics_workspace_id = azurerm_log_analytics_workspace.main.id
  tags                       = local.default_tags
}

resource "azurerm_container_app" "chat" {
  count = var.deploy_chat_app ? 1 : 0

  name                         = "${local.prefix}-chat"
  container_app_environment_id = azurerm_container_app_environment.chat[0].id
  resource_group_name          = azurerm_resource_group.main.name
  revision_mode                = "Single"
  tags                         = local.default_tags

  secret {
    name  = "api-key"
    value = var.create_poc_subscriptions ? azurerm_api_management_subscription.team_alpha[0].primary_key : "placeholder"
  }

  secret {
    name  = "registry-password"
    value = azurerm_container_registry.acr[0].admin_password
  }

  registry {
    server               = azurerm_container_registry.acr[0].login_server
    username             = azurerm_container_registry.acr[0].admin_username
    password_secret_name = "registry-password"
  }

  template {
    min_replicas = 0
    max_replicas = 1

    container {
      name   = "chat"
      image  = "${azurerm_container_registry.acr[0].login_server}/chat:latest"
      cpu    = 0.25
      memory = "0.5Gi"

      env {
        name  = "GATEWAY_URL"
        value = azurerm_api_management.main.gateway_url
      }
      env {
        name        = "API_KEY"
        secret_name = "api-key"
      }
      env {
        name  = "TEAM_ID"
        value = "team-alpha"
      }
      env {
        name  = "MODEL"
        value = var.primary_model.deployment_name
      }
    }
  }

  ingress {
    external_enabled = true
    target_port      = 5001
    transport        = "auto"

    traffic_weight {
      percentage      = 100
      latest_revision = true
    }
  }
}

# ===========================================================================
# AI Gateway Dev Portal (Static Web App)
# ===========================================================================
# Deploys the AI Gateway Dev Portal (https://github.com/Azure-Samples/ai-gateway-dev-portal)
# as an Azure Static Web App. Requires an Entra ID app registration.
# After tofu apply, build and deploy the app:
#   export VITE_AZURE_CLIENT_ID=<client-id>
#   npm run build
#   SWA_TOKEN=$(tofu output -raw dev_portal_deployment_token)
#   npx @azure/static-web-apps-cli deploy ./dist --deployment-token $SWA_TOKEN --env default
# ===========================================================================

resource "azurerm_static_web_app" "dev_portal" {
  count               = var.deploy_dev_portal ? 1 : 0
  name                = "${local.prefix}-dev-portal"
  resource_group_name = azurerm_resource_group.main.name
  location            = "westeurope"
  sku_tier            = "Free"
  sku_size            = "Free"
  tags                = local.default_tags
}
