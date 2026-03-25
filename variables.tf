# -----------------------------------------------------------------------------
# General
# -----------------------------------------------------------------------------
variable "subscription_id" {
  description = "Azure subscription ID"
  type        = string
}

variable "resource_group_name" {
  description = "Name of the resource group"
  type        = string
  default     = "rg-ai-gateway-demo"
}

variable "location" {
  description = "Azure region for all resources"
  type        = string
  default     = "swedencentral"
}

variable "environment" {
  description = "Environment tag (dev, staging, prod)"
  type        = string
  default     = "demo"
}

variable "project_name" {
  description = "Short project name used as resource name prefix"
  type        = string
  default     = "aigw"
}

# -----------------------------------------------------------------------------
# API Management
# -----------------------------------------------------------------------------
variable "apim_sku" {
  description = <<-EOT
    API Management SKU. Recommended:
      - BasicV2   ($150/mo)  : Dev/test, no VNet, no private endpoints
      - StandardV2 ($700/mo) : Production, VNet integration + private endpoints, 99.95% SLA
      - PremiumV2  ($2801/mo): Enterprise — full VNet injection, AZs, multi-region, workspaces
  EOT
  type        = string
  default     = "StandardV2"

  validation {
    condition     = contains(["BasicV2", "StandardV2", "PremiumV2"], var.apim_sku)
    error_message = "apim_sku must be one of: BasicV2, StandardV2, PremiumV2"
  }
}

variable "apim_publisher_name" {
  description = "Publisher name shown in the APIM developer portal"
  type        = string
  default     = "AI Gateway Demo"
}

variable "apim_publisher_email" {
  description = "Publisher contact email"
  type        = string
}

variable "create_poc_subscriptions" {
  description = "If true, create Team Alpha and Team Beta APIM subscriptions for demo use"
  type        = bool
  default     = true
}

variable "team_alpha_subscription_id" {
  description = "Subscription ID (name) for the Team Alpha APIM subscription"
  type        = string
  default     = "team-alpha"
}

variable "team_alpha_display_name" {
  description = "Display name for the Team Alpha APIM subscription"
  type        = string
  default     = "Team Alpha"
}

variable "team_beta_subscription_id" {
  description = "Subscription ID (name) for the Team Beta APIM subscription"
  type        = string
  default     = "team-beta"
}

variable "team_beta_display_name" {
  description = "Display name for the Team Beta APIM subscription"
  type        = string
  default     = "Team Beta"
}

# -----------------------------------------------------------------------------
# Azure OpenAI Model Deployments
# -----------------------------------------------------------------------------
variable "primary_model" {
  description = "Primary model deployment name and model ID"
  type = object({
    deployment_name = string
    model_name      = string
    model_version   = string
    capacity        = number
  })
  default = {
    deployment_name = "gpt-5-mini"
    model_name      = "gpt-5-mini"
    model_version   = "2025-08-07"
    capacity        = 30 # TPM in thousands
  }
}

variable "fallback_model" {
  description = "Fallback model deployment — lower cost, used when primary is throttled"
  type = object({
    deployment_name = string
    model_name      = string
    model_version   = string
    capacity        = number
  })
  default = {
    deployment_name = "gpt-5-nano"
    model_name      = "gpt-5-nano"
    model_version   = "2025-08-07"
    capacity        = 30
  }
}

variable "embedding_model" {
  description = "Embedding model for semantic caching"
  type = object({
    deployment_name = string
    model_name      = string
    model_version   = string
    capacity        = number
  })
  default = {
    deployment_name = "text-embedding-3-large"
    model_name      = "text-embedding-3-large"
    model_version   = "1"
    capacity        = 120
  }
}

# -----------------------------------------------------------------------------
# Redis (Semantic Caching)
# -----------------------------------------------------------------------------
variable "redis_sku" {
  description = "Azure Managed Redis SKU family (Balanced B, Memory-optimized M, Compute-optimized C)"
  type        = string
  default     = "Balanced_B1"
}

# -----------------------------------------------------------------------------
# Tags
# -----------------------------------------------------------------------------
variable "tags" {
  description = "Tags applied to all resources"
  type        = map(string)
  default     = {}
}

# -----------------------------------------------------------------------------
# Chat App (Container App)
# -----------------------------------------------------------------------------
variable "deploy_chat_app" {
  description = "Deploy the chat demo UI as an Azure Container App"
  type        = bool
  default     = false
}

variable "deploy_dev_portal" {
  description = "Deploy the AI Gateway Dev Portal as an Azure Static Web App"
  type        = bool
  default     = false
}

variable "dev_portal_client_id" {
  description = "Entra ID app registration client ID for the dev portal (required when deploy_dev_portal=true)"
  type        = string
  default     = ""
}
