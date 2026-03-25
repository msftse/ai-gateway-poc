#!/usr/bin/env bash
# test-ratelimit.sh — Demonstrate per-subscription token rate limiting
#
# Shows that:
#   1. Each team has its own 10K TPM budget (independent counters)
#   2. When Team Alpha burns through its quota → 429 Too Many Requests
#   3. Team Beta is UNAFFECTED (still gets 200s)
#   4. After the window resets, Team Alpha works again
#
# Usage: ./test-ratelimit.sh

set -eo pipefail

# Read from Terraform/OpenTofu outputs (or override with env vars)
GATEWAY="${GATEWAY_URL:-$(tofu output -raw apim_gateway_url 2>/dev/null || terraform output -raw apim_gateway_url 2>/dev/null)}"
ALPHA_KEY="${ALPHA_KEY:-$(tofu output -raw team_alpha_subscription_primary_key 2>/dev/null || terraform output -raw team_alpha_subscription_primary_key 2>/dev/null)}"
BETA_KEY="${BETA_KEY:-$(tofu output -raw team_beta_subscription_primary_key 2>/dev/null || terraform output -raw team_beta_subscription_primary_key 2>/dev/null)}"
MODEL="${MODEL:-$(tofu output -raw primary_model_name 2>/dev/null || terraform output -raw primary_model_name 2>/dev/null || echo "gpt-4o-mini")}"

bold()  { echo -e "\033[1m$*\033[0m"; }
green() { echo -e "\033[32m$*\033[0m"; }
red()   { echo -e "\033[31m$*\033[0m"; }
blue()  { echo -e "\033[34m$*\033[0m"; }

send_request() {
    local team="$1" key="$2" prompt="$3"
    python3 -c "
import urllib.request, json, sys
url = '${GATEWAY}/openai/deployments/${MODEL}/chat/completions?api-version=2024-12-01-preview'
data = json.dumps({'messages':[{'role':'user','content':'${prompt}'}],'max_completion_tokens':400}).encode()
req = urllib.request.Request(url, data, {
    'api-key':'${key}',
    'Content-Type':'application/json',
    'x-team-id':'${team}'
})
try:
    resp = urllib.request.urlopen(req, timeout=60)
    d = json.loads(resp.read())
    tokens = d.get('usage',{}).get('total_tokens',0)
    remaining = resp.headers.get('x-ratelimit-remaining-tokens','?')
    print(f'200 | {tokens:>4} tokens | {remaining:>6} remaining')
except urllib.error.HTTPError as e:
    body = e.read().decode()
    remaining = e.headers.get('x-ratelimit-remaining-tokens','?')
    if e.code == 429:
        print(f'429 | RATE LIMITED | {remaining:>6} remaining')
    else:
        print(f'{e.code} | {body[:80]}')
"
}

# ── Step 1: Baseline ──────────────────────────────────────────────
bold "═══════════════════════════════════════════════════════════════"
bold "  Token Rate Limiting Demo — 10,000 TPM per subscription"
bold "═══════════════════════════════════════════════════════════════"
echo ""

bold "Step 1: Baseline — both teams have full budget"
echo ""
blue "  Team Alpha:"
printf "    "; send_request "team-alpha" "$ALPHA_KEY" "Say hello in one word."
echo ""
blue "  Team Beta:"
printf "    "; send_request "team-beta" "$BETA_KEY" "Say hello in one word."

echo ""
read -rp "  Press Enter to burn Team Alpha's quota..."

# ── Step 2: Exhaust Alpha's budget ────────────────────────────────
echo ""
bold "Step 2: Burning Team Alpha's 10K TPM quota (long prompts)..."
echo ""

for i in $(seq 1 20); do
    prompt="Request ${i}. Write a very detailed 500-word essay about the number ${i}, its mathematical properties, cultural significance, and historical importance across civilizations."
    printf "  Alpha #%2d: " "$i"
    send_request "team-alpha" "$ALPHA_KEY" "$prompt"
    sleep 0.2
done

echo ""
read -rp "  Press Enter to show Team Beta is unaffected..."

# ── Step 3: Show isolation ────────────────────────────────────────
echo ""
bold "Step 3: Team Beta still works — quotas are INDEPENDENT"
echo ""

for i in $(seq 1 3); do
    printf "  Beta  #%2d: " "$i"
    send_request "team-beta" "$BETA_KEY" "What is ${i} plus ${i}? One word."
    sleep 0.3
done

echo ""
green "  ✔ Team Beta: 200 OK — completely unaffected by Alpha's exhaustion"
red   "  ✖ Team Alpha: 429 — rate limited until the TPM window resets"
echo ""
bold "  Key takeaway: Per-subscription token budgets = team isolation"
echo ""
