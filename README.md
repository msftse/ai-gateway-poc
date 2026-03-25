# Azure AI Gateway POC

*Created by Nadav Ben Haim*

APIM-based AI gateway with 7 declarative policies. OpenTofu IaC (Terraform-compatible).

![Architecture](diagram.png)

---

## What gets deployed

| Resource | Purpose |
|----------|---------|
| **API Management** (Standard v2) | Gateway — rate limits, caching, content safety, routing |
| **Azure OpenAI x 2** (Sweden Central + West US) | Primary + failover backends |
| **text-embedding-3-large** | Vectors for semantic caching |
| **Azure Managed Redis** | Semantic cache store |
| **App Insights + Log Analytics** | Token metrics + LLM logging |
| **AI Content Safety** | Prompt screening |
| **Managed Identity** | Zero API keys to backends |
| **Container App + ACR** *(optional)* | Chat UI |

**Cost:** ~$715/mo (Standard v2) or ~$220/mo (Basic v2 — same features, no VNet).

> **Note:** The APIM API must be imported via the Azure Portal using
> **Microsoft Foundry** (APIs → + Add API → Microsoft Foundry → Azure OpenAI
> compatibility). This sets the internal API type required for LLM logging
> and `azure-openai-*` policy support.

---

## Deploy

Requires: Azure subscription (Contributor + RBAC Administrator), [OpenTofu](https://opentofu.org/) ≥ 1.6 (or Terraform ≥ 1.5), Azure CLI.

```bash
cp terraform.tfvars.example terraform.tfvars
# Set subscription_id and apim_publisher_email
tofu init && tofu apply
```

---

## Usage

```bash
GATEWAY=$(tofu output -raw apim_gateway_url)
KEY=$(tofu output -raw team_alpha_subscription_primary_key)
MODEL=$(tofu output -raw primary_model_name)

curl -X POST "$GATEWAY/openai/deployments/$MODEL/chat/completions?api-version=2024-12-01-preview" \
  -H "api-key: $KEY" -H "Content-Type: application/json" -H "x-team-id: team-alpha" \
  -d '{"messages":[{"role":"user","content":"Hello"}]}'
```

Works with the OpenAI Python SDK:

```python
from openai import AzureOpenAI
client = AzureOpenAI(
    azure_endpoint="<GATEWAY_URL>",
    api_key="<APIM_SUBSCRIPTION_KEY>",
    api_version="2024-12-01-preview",
    default_headers={"x-team-id": "my-team"},
)
```

---

## The 7 policies

All in `policies/policy-all-capabilities.xml`, chained in order:

| # | Policy | What it does |
|---|--------|-------------|
| 1 | Managed identity auth | Authenticates to backends — no API keys |
| 2 | Require x-team-id | Rejects requests without caller ID (400) |
| 3 | Token rate limiting | Tiered by product: Standard 10K, Premium 20K TPM (`azure-openai-token-limit`) |
| 4 | Semantic caching | Redis vector similarity — repeated prompts return instantly |
| 5 | Content safety | Blocks harmful content before it reaches the model (403) |
| 6 | Load balancing + retry | Priority backend pool with circuit breaker, retries 429/503 |
| 7 | Token metrics | Logs tokens by team/product/model/IP to App Insights (`azure-openai-emit-token-metric`) |

---

## Chat UI

Flask app in `chat/` that exercises all 7 policies visually.

```bash
# Deploy
tofu apply -var deploy_chat_app=true

# Run locally
cd chat && pip install flask && \
  GATEWAY_URL=$(tofu output -raw apim_gateway_url) \
  API_KEY=$(tofu output -raw team_alpha_subscription_primary_key) \
  python3 app.py
```

---

## Test scripts

| Script | What it tests |
|--------|--------------|
| `test-failover.sh` | Throttles primary backend, shows traffic shift to secondary region |
| `test-ratelimit.sh` | Burns Team Alpha's 10K TPM quota, shows Team Beta (Premium) is unaffected |

Both read configuration from `tofu output` at runtime — no hardcoded values.

---

## Semantic caching notes

- Uses `azure-openai-semantic-cache-lookup` / `azure-openai-semantic-cache-store`
- Threshold: start at 0.05 (strict). Above 0.20 risks mismatches.
- **Gotcha:** RediSearch treats hyphens as negation. Fix: `@(context.Subscription.Id.Replace("-", "_"))`

---

## Monitoring (KQL)

**Token usage by team** (App Insights → Logs):

```kql
customMetrics
| where name == "Total Tokens"
| extend team = tostring(customDimensions["Team ID"]),
         model = tostring(customDimensions["Model"])
| summarize TotalTokens = sum(value) by team, model, bin(timestamp, 5m)
| render timechart
```

**Chargeback:**

```kql
customMetrics
| where name == "Total Tokens"
| extend team = tostring(customDimensions["Team ID"]),
         product = tostring(customDimensions["Product"]),
         model = tostring(customDimensions["Model"])
| summarize TotalTokens = sum(value) by team, product, model
| order by TotalTokens desc
```

Available metrics: `Total Tokens`, `Prompt Tokens`, `Completion Tokens`, `Completion Reasoning Tokens`, `Prompt Cached Tokens`.

Dimensions: `Subscription ID`, `Team ID`, `Model`, `API ID`, `Client IP`, `Region`, `Service Name`.

---

## Troubleshooting

| Issue | Fix |
|-------|-----|
| Cache never hits | Hyphens in `vary-by` — use `.Replace("-", "_")` |
| Empty model responses | Increase `max_completion_tokens` |
| Redis takes 5+ min to create | Normal — wait |
| Policy validation 400 | Re-run `tofu apply` (backends not yet created) |

---

## References

- [AI Gateway capabilities](https://learn.microsoft.com/azure/api-management/genai-gateway-capabilities)
- [AI Gateway Labs](https://github.com/Azure-Samples/AI-Gateway/)
- [Import a Microsoft Foundry API](https://learn.microsoft.com/azure/api-management/azure-ai-foundry-api)
- [Token rate limiting policy](https://learn.microsoft.com/azure/api-management/azure-openai-token-limit-policy)
- [Token metrics policy](https://learn.microsoft.com/azure/api-management/azure-openai-emit-token-metric-policy)
- [Semantic cache policy](https://learn.microsoft.com/azure/api-management/azure-openai-semantic-cache-lookup-policy)
- [Content safety policy](https://learn.microsoft.com/azure/api-management/llm-content-safety-policy)
