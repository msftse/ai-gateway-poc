#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# deploy.sh — Terraform wrapper for Azure AI Gateway Demo
# ---------------------------------------------------------------------------
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

bold()  { echo -e "\033[1m$*\033[0m"; }
info()  { echo -e "\033[34m→ $*\033[0m"; }
ok()    { echo -e "\033[32m✔ $*\033[0m"; }
err()   { echo -e "\033[31m✖ $*\033[0m" >&2; }

# --- Pre-flight checks ---
for cmd in terraform az; do
  if ! command -v "$cmd" &>/dev/null; then
    err "$cmd is not installed. Please install it first."
    exit 1
  fi
done

if [[ ! -f terraform.tfvars ]]; then
  err "terraform.tfvars not found."
  info "Copy terraform.tfvars.example → terraform.tfvars and fill in your values."
  exit 1
fi

# --- Init ---
bold "1/3  Initializing Terraform..."
terraform init -upgrade

# --- Plan ---
bold "2/3  Planning..."
terraform plan -out=tfplan

# --- Confirm and Apply ---
echo ""
read -rp "Apply this plan? [y/N] " confirm
if [[ "$confirm" =~ ^[Yy]$ ]]; then
  bold "3/3  Applying..."
  terraform apply tfplan
  rm -f tfplan

  echo ""
  ok "Deployment complete!"
  echo ""
  bold "Key outputs:"
  terraform output -no-color
else
  info "Cancelled. Run 'terraform apply tfplan' manually when ready."
fi
