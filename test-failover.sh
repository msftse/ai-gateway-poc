#!/usr/bin/env bash
# test-failover.sh — Test APIM backend pool failover (interactive + automated)
#
# Three stops:
#   1. Sends a single prompt to show PRIMARY backend (baseline)
#   2. Throttles primary to 1K TPM, flushes cache, rapid-fires 15 prompts
#   3. Restores primary to 30K TPM
#
# Usage: ./test-failover.sh

set -eo pipefail

# Read from Terraform/OpenTofu outputs (or override with env vars)
SUB="${SUBSCRIPTION_ID:-$(tofu output -raw subscription_id 2>/dev/null || terraform output -raw subscription_id 2>/dev/null)}"
RG="${RESOURCE_GROUP:-$(tofu output -raw resource_group_name 2>/dev/null || terraform output -raw resource_group_name 2>/dev/null)}"
PREFIX="${PREFIX:-$(tofu output -raw prefix 2>/dev/null || terraform output -raw prefix 2>/dev/null || echo "aigw")}"
PRIMARY="${PREFIX}-aoai-primary"
MODEL="${MODEL:-$(tofu output -raw primary_model_name 2>/dev/null || terraform output -raw primary_model_name 2>/dev/null || echo "gpt-4o-mini")}"
DEPLOY_URL="https://management.azure.com/subscriptions/$SUB/resourceGroups/$RG/providers/Microsoft.CognitiveServices/accounts/$PRIMARY/deployments/$MODEL?api-version=2024-10-01"
GATEWAY="${GATEWAY_URL:-$(tofu output -raw apim_gateway_url 2>/dev/null || terraform output -raw apim_gateway_url 2>/dev/null)}"
API_KEY="${API_KEY:-$(tofu output -raw team_alpha_subscription_primary_key 2>/dev/null || terraform output -raw team_alpha_subscription_primary_key 2>/dev/null)}"

restore_primary() {
  echo ""
  echo "  Restoring primary to 30K TPM..."
  az rest --method patch --url "$DEPLOY_URL" \
    --body '{"sku":{"name":"GlobalStandard","capacity":30}}' \
    -o none 2>/dev/null || true
  echo "  Done."
}
trap restore_primary EXIT

# ── Step 1: Baseline ─────────────────────────────────────────────
echo "=== Step 1: Baseline — single prompt to show PRIMARY backend ==="
python3 -c "
import json, urllib.request, ssl, time
ctx = ssl.create_default_context()
url = '${GATEWAY}/openai/deployments/${MODEL}/chat/completions?api-version=2024-12-01-preview'
data = json.dumps({'messages':[{'role':'user','content':'What is 1+1? Answer in one word.'}],'max_completion_tokens':10}).encode()
req = urllib.request.Request(url, data, {'api-key':'${API_KEY}','Content-Type':'application/json','x-team-id':'team-alpha'})
start = time.time()
resp = urllib.request.urlopen(req, timeout=30, context=ctx)
elapsed = time.time() - start
region = resp.headers.get('x-ms-region','?')
label = 'PRIMARY (Sweden Central)' if 'Sweden' in region else 'SECONDARY (West US)'
print(f'  HTTP {resp.status} | {elapsed:.1f}s | {label}')
"
echo ""
read -rp "  Press Enter to throttle primary and rapid-fire prompts..."

# ── Step 2: Throttle + rapid-fire ─────────────────────────────────
echo ""
echo "=== Step 2: Throttling primary to 1K TPM + rapid-firing 15 prompts ==="

# Reduce TPM
az rest --method patch --url "$DEPLOY_URL" \
  --body '{"sku":{"name":"GlobalStandard","capacity":1}}' \
  -o none 2>/dev/null || true

# Flush cache (reads Redis connection from Terraform/OpenTofu output)
REDIS_HOST="${REDIS_HOST:-$(tofu output -raw redis_hostname 2>/dev/null || terraform output -raw redis_hostname 2>/dev/null || echo "")}"
REDIS_KEY="${REDIS_KEY:-$(tofu output -raw redis_access_key 2>/dev/null || terraform output -raw redis_access_key 2>/dev/null || echo "")}"
if [ -n "$REDIS_HOST" ] && [ -n "$REDIS_KEY" ]; then
  python3 -c "
import redis
r = redis.Redis(host='${REDIS_HOST}', port=10000,
    password='${REDIS_KEY}', ssl=True, ssl_cert_reqs='none')
r.flushdb()
print('  Redis flushed. Primary at 1K TPM. Firing...')
"
else
  echo "  Skipping Redis flush (no Redis credentials found). Firing..."
fi

# Rapid-fire (sequential, per AI Gateway Labs pattern — 100ms between requests)
python3 << 'PYEOF'
import json, urllib.request, ssl, time

ctx = ssl.create_default_context()
API_KEY = "${API_KEY}"
GATEWAY = "${GATEWAY}"
MODEL = "${MODEL}"

print()
for i in range(1, 16):
    url = f"{GATEWAY}/openai/deployments/{MODEL}/chat/completions?api-version=2024-12-01-preview"
    prompt = f"Request {i} at {time.time_ns()}. Write about the number {i} in 200 words."
    data = json.dumps({"messages":[{"role":"user","content":prompt}],"max_completion_tokens":400}).encode()
    req = urllib.request.Request(url, data, {
        "api-key": API_KEY, "Content-Type": "application/json", "x-team-id": "team-alpha"
    })
    start = time.time()
    try:
        resp = urllib.request.urlopen(req, timeout=90, context=ctx)
        elapsed = time.time() - start
        region = resp.headers.get("x-ms-region", "?")
        d = json.loads(resp.read())
        tokens = d.get("usage",{}).get("total_tokens","?")
        label = "PRIMARY (Sweden Central)" if "Sweden" in region else ("SECONDARY (West US)" if "West" in region else region)
        print(f"  #{i:2d}: 200 | {elapsed:5.1f}s | {tokens:>5} tok | {label}")
    except urllib.error.HTTPError as e:
        elapsed = time.time() - start
        print(f"  #{i:2d}: {e.code} | {elapsed:5.1f}s | THROTTLED")
    time.sleep(0.1)

PYEOF

echo ""
read -rp "  Press Enter to restore primary..."

# ── Step 3: Restore ──────────────────────────────────────────────
echo ""
echo "=== Step 3: Restoring primary ==="
# (handled by trap EXIT)
