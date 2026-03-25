// ============================================================================
// Azure AI Gateway Demo — Bicep Alternative
// ============================================================================
// This mirrors the Terraform deployment (main.tf) for BASE RESOURCES ONLY.
//
// IMPORTANT: This Bicep file deploys the underlying Azure resources (Foundry,
// Redis, APIM, Content Safety, App Insights, Managed Identity) but does NOT
// configure:
//   - APIM backends or backend pools (load balancing / circuit breaker)
//   - APIM API definitions or operations
//   - APIM products (team-based access tiers)
//   - APIM policies (rate limiting, caching, content safety, metrics)
//   - APIM logger or diagnostics
//   - APIM named values
//
// After deploying with Bicep, you must configure these manually in the Azure
// Portal or via Azure CLI / REST API. For a fully automated deployment that
// includes all APIM configuration, use the Terraform path (main.tf + deploy.sh).
//
// Deploy with:
//   az group create -n rg-ai-gateway-demo -l swedencentral
//   az deployment group create -g rg-ai-gateway-demo -f main.bicep \
//     -p apimPublisherEmail='admin@yourcompany.com'
// ============================================================================

targetScope = 'resourceGroup'

// --- Parameters ---
@description('Azure region for all resources')
param location string = 'swedencentral'

@description('Short project prefix')
param projectName string = 'aigw'

@description('Environment tag')
param environment string = 'demo'

@description('API Management publisher email')
param apimPublisherEmail string

@description('API Management publisher name')
param apimPublisherName string = 'AI Gateway Demo'

@description('API Management SKU')
@allowed(['BasicV2', 'StandardV2', 'PremiumV2'])
param apimSku string = 'StandardV2'

@description('Primary model name')
param primaryModelName string = 'gpt-5-mini'

@description('Fallback model name')
param fallbackModelName string = 'gpt-5-nano'

@description('Model version')
param modelVersion string = '2025-08-07'

@description('Model capacity in thousands of TPM')
param modelCapacity int = 30

@description('Embedding model capacity in thousands of TPM')
param embeddingCapacity int = 120

// --- Variables ---
var prefix = '${projectName}-${environment}'
var defaultTags = {
  project: 'ai-gateway-demo'
  environment: environment
  managed_by: 'bicep'
}

// ============================================================================
// Managed Identity
// ============================================================================
resource managedIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: '${prefix}-id'
  location: location
  tags: defaultTags
}

// ============================================================================
// Microsoft Foundry — Primary
// ============================================================================
resource aoaiPrimary 'Microsoft.CognitiveServices/accounts@2024-10-01' = {
  name: '${prefix}-aoai-primary'
  location: location
  kind: 'AIServices'
  sku: { name: 'S0' }
  tags: defaultTags
  properties: {
    customSubDomainName: '${prefix}-aoai-primary'
    publicNetworkAccess: 'Enabled'
  }
}

resource primaryModelDeployment 'Microsoft.CognitiveServices/accounts/deployments@2024-10-01' = {
  parent: aoaiPrimary
  name: primaryModelName
  sku: { name: 'GlobalStandard', capacity: modelCapacity }
  properties: {
    model: {
      format: 'OpenAI'
      name: primaryModelName
      version: modelVersion
    }
  }
}

resource primaryFallbackDeployment 'Microsoft.CognitiveServices/accounts/deployments@2024-10-01' = {
  parent: aoaiPrimary
  name: fallbackModelName
  sku: { name: 'GlobalStandard', capacity: modelCapacity }
  properties: {
    model: {
      format: 'OpenAI'
      name: fallbackModelName
      version: modelVersion
    }
  }
  dependsOn: [primaryModelDeployment]
}

resource embeddingDeployment 'Microsoft.CognitiveServices/accounts/deployments@2024-10-01' = {
  parent: aoaiPrimary
  name: 'text-embedding-3-large'
  sku: { name: 'GlobalStandard', capacity: embeddingCapacity }
  properties: {
    model: {
      format: 'OpenAI'
      name: 'text-embedding-3-large'
      version: '1'
    }
  }
  dependsOn: [primaryFallbackDeployment]
}

// ============================================================================
// Microsoft Foundry — Secondary
// ============================================================================
resource aoaiSecondary 'Microsoft.CognitiveServices/accounts@2024-10-01' = {
  name: '${prefix}-aoai-secondary'
  location: location
  kind: 'AIServices'
  sku: { name: 'S0' }
  tags: defaultTags
  properties: {
    customSubDomainName: '${prefix}-aoai-secondary'
    publicNetworkAccess: 'Enabled'
  }
}

resource secondaryModelDeployment 'Microsoft.CognitiveServices/accounts/deployments@2024-10-01' = {
  parent: aoaiSecondary
  name: primaryModelName
  sku: { name: 'GlobalStandard', capacity: modelCapacity }
  properties: {
    model: {
      format: 'OpenAI'
      name: primaryModelName
      version: modelVersion
    }
  }
}

resource secondaryFallbackDeployment 'Microsoft.CognitiveServices/accounts/deployments@2024-10-01' = {
  parent: aoaiSecondary
  name: fallbackModelName
  sku: { name: 'GlobalStandard', capacity: modelCapacity }
  properties: {
    model: {
      format: 'OpenAI'
      name: fallbackModelName
      version: modelVersion
    }
  }
  dependsOn: [secondaryModelDeployment]
}

// ============================================================================
// RBAC — Cognitive Services OpenAI User
// ============================================================================
var cogServicesOpenAIUserRole = '5e0bd9bd-7b93-4f28-af87-19fc36ad61bd'

resource rbacPrimary 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(aoaiPrimary.id, managedIdentity.id, cogServicesOpenAIUserRole)
  scope: aoaiPrimary
  properties: {
    principalId: managedIdentity.properties.principalId
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', cogServicesOpenAIUserRole)
    principalType: 'ServicePrincipal'
  }
}

resource rbacSecondary 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(aoaiSecondary.id, managedIdentity.id, cogServicesOpenAIUserRole)
  scope: aoaiSecondary
  properties: {
    principalId: managedIdentity.properties.principalId
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', cogServicesOpenAIUserRole)
    principalType: 'ServicePrincipal'
  }
}

// ============================================================================
// Log Analytics + Application Insights
// ============================================================================
resource logAnalytics 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: '${prefix}-law'
  location: location
  tags: defaultTags
  properties: {
    sku: { name: 'PerGB2018' }
    retentionInDays: 30
  }
}

resource appInsights 'Microsoft.Insights/components@2020-02-02' = {
  name: '${prefix}-ai'
  location: location
  kind: 'web'
  tags: defaultTags
  properties: {
    Application_Type: 'web'
    WorkspaceResourceId: logAnalytics.id
  }
}

// ============================================================================
// Azure AI Content Safety
// ============================================================================
resource contentSafety 'Microsoft.CognitiveServices/accounts@2024-10-01' = {
  name: '${prefix}-contentsafety'
  location: location
  kind: 'ContentSafety'
  sku: { name: 'S0' }
  tags: defaultTags
  properties: {
    customSubDomainName: '${prefix}-contentsafety'
    publicNetworkAccess: 'Enabled'
  }
}

// ============================================================================
// Azure Managed Redis (Semantic Caching)
// ============================================================================
resource redis 'Microsoft.Cache/redisEnterprise@2024-09-01-preview' = {
  name: '${replace(prefix, '-', '')}redis'
  location: location
  tags: defaultTags
  sku: { name: 'Balanced_B1' }
  properties: {
    minimumTlsVersion: '1.2'
  }
}

resource redisDb 'Microsoft.Cache/redisEnterprise/databases@2024-09-01-preview' = {
  parent: redis
  name: 'default'
  properties: {
    clientProtocol: 'Encrypted'
    evictionPolicy: 'NoEviction'
    clusteringPolicy: 'EnterpriseCluster'
    modules: [
      { name: 'RediSearch' }
    ]
  }
}

// ============================================================================
// API Management (Standard v2)
// ============================================================================
resource apim 'Microsoft.ApiManagement/service@2024-05-01' = {
  name: '${prefix}-apim'
  location: location
  tags: defaultTags
  sku: {
    name: apimSku
    capacity: 1
  }
  identity: {
    type: 'SystemAssigned, UserAssigned'
    userAssignedIdentities: {
      '${managedIdentity.id}': {}
    }
  }
  properties: {
    publisherName: apimPublisherName
    publisherEmail: apimPublisherEmail
  }
}

// ============================================================================
// Outputs
// ============================================================================
output apimGatewayUrl string = apim.properties.gatewayUrl
output apimDeveloperPortalUrl string = apim.properties.developerPortalUrl
output aoaiPrimaryEndpoint string = aoaiPrimary.properties.endpoint
output aoaiSecondaryEndpoint string = aoaiSecondary.properties.endpoint
output managedIdentityClientId string = managedIdentity.properties.clientId
output appInsightsConnectionString string = appInsights.properties.ConnectionString
