#!/usr/bin/env bash
# ============================================================
# tf.sh — Convenience wrapper for Terraform with per-branch workspaces
#
# Usage:
#   ./scripts/tf.sh <branch> <terraform-command> [args...]
#
# Examples:
#   ./scripts/tf.sh milan init
#   ./scripts/tf.sh milan plan
#   ./scripts/tf.sh milan apply -auto-approve
#   ./scripts/tf.sh milan destroy
#   ./scripts/tf.sh london output
# ============================================================
set -euo pipefail

if [[ $# -lt 2 ]]; then
  echo "Usage: $0 <branch-name> <terraform-command> [args...]"
  echo "Example: $0 milan apply"
  exit 1
fi

BRANCH="$1"
shift
TF_CMD="$1"
shift

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${PROJECT_ROOT}/terraform"

# Load .env so TF_VAR_* variables are available
if [[ -f "${PROJECT_ROOT}/.env" ]]; then
  set -a
  source "${PROJECT_ROOT}/.env"
  set +a
fi

# Ensure branch variable is set for locals.tf
export TF_VAR_branch_name="${BRANCH}"

# Ensure init has been run
if [[ ! -d ".terraform" ]] && [[ "${TF_CMD}" != "init" ]]; then
  echo "==> Auto-running 'terraform init' (first time)"
  terraform init
fi

# Select or create the workspace
if [[ "${TF_CMD}" != "init" ]]; then
  if ! terraform workspace list | grep -q " ${BRANCH}$"; then
    echo "==> Creating new workspace: ${BRANCH}"
    terraform workspace new "${BRANCH}"
  else
    terraform workspace select "${BRANCH}"
  fi
fi

# Run the command
echo "==> terraform ${TF_CMD} (workspace: ${BRANCH})"
exec terraform "${TF_CMD}" "$@"
