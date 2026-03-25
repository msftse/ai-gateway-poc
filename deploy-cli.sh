#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# deploy-cli.sh — Azure CLI-only deployment (alternative to Terraform)
# ---------------------------------------------------------------------------
# This script deploys the same BASE RESOURCES as main.tf using pure Azure CLI.
# Use this if your org doesn't use Terraform.
#
# LIMITATIONS (compared to the Terraform deployment):
#   - Does NOT create Azure Managed Redis (needed for semantic caching)
#   - Does NOT configure APIM backends, backend pools, or circuit breakers
#   - Does NOT create APIM API definitions, operations, or policies
#   - Does NOT create APIM products (team access tiers)
#   - Does NOT configure APIM named values, logger, or diagnostics
#
# After this script completes, you must configure these manually via the
# Azure Portal or REST API. For a fully automated deployment, use Terraform.
#
# Required environment variables:
#   SUBSCRIPTION_ID  — Azure subscription ID
#   PUBLISHER_EMAIL  — APIM publisher contact email
#
# Optional environment variables (with defaults):
#   RESOURCE_GROUP   — Resource group name (default: rg-ai-gateway-demo)
#   LOCATION         — Azure region (default: swedencentral)
#   PREFIX           — Resource name prefix (default: aigw-demo)
#   APIM_SKU         — APIM tier (default: StandardV2)
#   PUBLISHER_NAME   — APIM publisher name (default: AI Gateway Demo)
# ---------------------------------------------------------------------------
set -euo pipefail

bold()  { echo -e "\033[1m$*\033[0m"; }
info()  { echo -e "\033[34m→ $*\033[0m"; }
ok()    { echo -e "\033[32m✔ $*\033[0m"; }

# --- Configuration (edit these) ---
SUBSCRIPTION_ID="${SUBSCRIPTION_ID:?Set SUBSCRIPTION_ID env var}"
RESOURCE_GROUP="${RESOURCE_GROUP:-rg-ai-gateway-demo}"
LOCATION="${LOCATION:-swedencentral}"
PREFIX="${PREFIX:-aigw-demo}"
APIM_SKU="${APIM_SKU:-StandardV2}"
PUBLISHER_EMAIL="${PUBLISHER_EMAIL:?Set PUBLISHER_EMAIL env var}"
PUBLISHER_NAME="${PUBLISHER_NAME:-AI Gateway Demo}"

PRIMARY_MODEL_NAME="gpt-5-mini"
PRIMARY_MODEL_VERSION="2025-08-07"
FALLBACK_MODEL_NAME="gpt-5-nano"
FALLBACK_MODEL_VERSION="2025-08-07"
EMBEDDING_MODEL_NAME="text-embedding-3-large"
EMBEDDING_MODEL_VERSION="1"

az account set --subscription "$SUBSCRIPTION_ID"

# --- Resource Group ---
bold "1/9  Creating Resource Group..."
az group create --name "$RESOURCE_GROUP" --location "$LOCATION" --tags project=ai-gateway-demo

# --- Managed Identity ---
bold "2/9  Creating Managed Identity..."
IDENTITY_ID=$(az identity create \
  --name "${PREFIX}-id" \
  --resource-group "$RESOURCE_GROUP" \
  --location "$LOCATION" \
  --query id -o tsv)

IDENTITY_PRINCIPAL=$(az identity show \
  --ids "$IDENTITY_ID" \
  --query principalId -o tsv)

IDENTITY_CLIENT_ID=$(az identity show \
  --ids "$IDENTITY_ID" \
  --query clientId -o tsv)

# --- Microsoft Foundry — Primary ---
bold "3/9  Creating Microsoft Foundry (Primary)..."
az cognitiveservices account create \
  --name "${PREFIX}-aoai-primary" \
  --resource-group "$RESOURCE_GROUP" \
  --location "$LOCATION" \
  --kind AIServices \
  --sku S0 \
  --custom-domain "${PREFIX}-aoai-primary"

AOAI_PRIMARY_ENDPOINT=$(az cognitiveservices account show \
  --name "${PREFIX}-aoai-primary" \
  --resource-group "$RESOURCE_GROUP" \
  --query properties.endpoint -o tsv)

info "Deploying $PRIMARY_MODEL_NAME..."
az cognitiveservices account deployment create \
  --name "${PREFIX}-aoai-primary" \
  --resource-group "$RESOURCE_GROUP" \
  --deployment-name "$PRIMARY_MODEL_NAME" \
  --model-name "$PRIMARY_MODEL_NAME" \
  --model-version "$PRIMARY_MODEL_VERSION" \
  --model-format OpenAI \
  --sku-name GlobalStandard \
  --sku-capacity 30

info "Deploying $FALLBACK_MODEL_NAME..."
az cognitiveservices account deployment create \
  --name "${PREFIX}-aoai-primary" \
  --resource-group "$RESOURCE_GROUP" \
  --deployment-name "$FALLBACK_MODEL_NAME" \
  --model-name "$FALLBACK_MODEL_NAME" \
  --model-version "$FALLBACK_MODEL_VERSION" \
  --model-format OpenAI \
  --sku-name GlobalStandard \
  --sku-capacity 30

info "Deploying $EMBEDDING_MODEL_NAME..."
az cognitiveservices account deployment create \
  --name "${PREFIX}-aoai-primary" \
  --resource-group "$RESOURCE_GROUP" \
  --deployment-name "$EMBEDDING_MODEL_NAME" \
  --model-name "$EMBEDDING_MODEL_NAME" \
  --model-version "$EMBEDDING_MODEL_VERSION" \
  --model-format OpenAI \
  --sku-name GlobalStandard \
  --sku-capacity 120

# --- Microsoft Foundry — Secondary ---
bold "4/9  Creating Microsoft Foundry (Secondary)..."
az cognitiveservices account create \
  --name "${PREFIX}-aoai-secondary" \
  --resource-group "$RESOURCE_GROUP" \
  --location "$LOCATION" \
  --kind AIServices \
  --sku S0 \
  --custom-domain "${PREFIX}-aoai-secondary"

AOAI_SECONDARY_ENDPOINT=$(az cognitiveservices account show \
  --name "${PREFIX}-aoai-secondary" \
  --resource-group "$RESOURCE_GROUP" \
  --query properties.endpoint -o tsv)

az cognitiveservices account deployment create \
  --name "${PREFIX}-aoai-secondary" \
  --resource-group "$RESOURCE_GROUP" \
  --deployment-name "$PRIMARY_MODEL_NAME" \
  --model-name "$PRIMARY_MODEL_NAME" \
  --model-version "$PRIMARY_MODEL_VERSION" \
  --model-format OpenAI \
  --sku-name GlobalStandard \
  --sku-capacity 30

az cognitiveservices account deployment create \
  --name "${PREFIX}-aoai-secondary" \
  --resource-group "$RESOURCE_GROUP" \
  --deployment-name "$FALLBACK_MODEL_NAME" \
  --model-name "$FALLBACK_MODEL_NAME" \
  --model-version "$FALLBACK_MODEL_VERSION" \
  --model-format OpenAI \
  --sku-name GlobalStandard \
  --sku-capacity 30

# --- RBAC ---
bold "5/9  Assigning RBAC..."
AOAI_PRIMARY_ID=$(az cognitiveservices account show \
  --name "${PREFIX}-aoai-primary" \
  --resource-group "$RESOURCE_GROUP" \
  --query id -o tsv)

AOAI_SECONDARY_ID=$(az cognitiveservices account show \
  --name "${PREFIX}-aoai-secondary" \
  --resource-group "$RESOURCE_GROUP" \
  --query id -o tsv)

az role assignment create \
  --assignee-object-id "$IDENTITY_PRINCIPAL" \
  --assignee-principal-type ServicePrincipal \
  --role "Cognitive Services OpenAI User" \
  --scope "$AOAI_PRIMARY_ID"

az role assignment create \
  --assignee-object-id "$IDENTITY_PRINCIPAL" \
  --assignee-principal-type ServicePrincipal \
  --role "Cognitive Services OpenAI User" \
  --scope "$AOAI_SECONDARY_ID"

# --- Log Analytics + App Insights ---
bold "6/9  Creating observability resources..."
az monitor log-analytics workspace create \
  --workspace-name "${PREFIX}-law" \
  --resource-group "$RESOURCE_GROUP" \
  --location "$LOCATION" \
  --retention-time 30

LAW_ID=$(az monitor log-analytics workspace show \
  --workspace-name "${PREFIX}-law" \
  --resource-group "$RESOURCE_GROUP" \
  --query id -o tsv)

az monitor app-insights component create \
  --app "${PREFIX}-ai" \
  --resource-group "$RESOURCE_GROUP" \
  --location "$LOCATION" \
  --workspace "$LAW_ID" \
  --application-type web

# --- Content Safety ---
bold "7/9  Creating Azure AI Content Safety..."
az cognitiveservices account create \
  --name "${PREFIX}-contentsafety" \
  --resource-group "$RESOURCE_GROUP" \
  --location "$LOCATION" \
  --kind ContentSafety \
  --sku S0 \
  --custom-domain "${PREFIX}-contentsafety"

# --- API Management ---
bold "8/9  Creating API Management ($APIM_SKU)... (this takes several minutes)"
az apim create \
  --name "${PREFIX}-apim" \
  --resource-group "$RESOURCE_GROUP" \
  --location "$LOCATION" \
  --publisher-name "$PUBLISHER_NAME" \
  --publisher-email "$PUBLISHER_EMAIL" \
  --sku-name "$APIM_SKU" \
  --sku-capacity 1

info "Assigning managed identity to APIM..."
APIM_ID=$(az apim show --name "${PREFIX}-apim" --resource-group "$RESOURCE_GROUP" --query id -o tsv)
az rest --method PATCH \
  --url "https://management.azure.com${APIM_ID}?api-version=2024-05-01" \
  --body "$(cat <<EOF
{
  "identity": {
    "type": "SystemAssigned, UserAssigned",
    "userAssignedIdentities": {
      "${IDENTITY_ID}": {}
    }
  }
}
EOF
)"

# --- Summary ---
bold "9/9  Done!"
echo ""
ok "All resources deployed to resource group: $RESOURCE_GROUP"
echo ""
echo "  APIM Gateway URL:     https://${PREFIX}-apim.azure-api.net"
echo "  AOAI Primary:         $AOAI_PRIMARY_ENDPOINT"
echo "  AOAI Secondary:       $AOAI_SECONDARY_ENDPOINT"
echo "  Managed Identity:     $IDENTITY_CLIENT_ID"
echo ""
info "Next steps:"
echo "  1. Configure APIM backends, API, and policies (see README.md)"
echo "  2. Create subscriptions for your teams in the APIM portal"
echo "  3. Test: curl the gateway URL with your subscription key"
