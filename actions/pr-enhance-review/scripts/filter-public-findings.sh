#!/bin/bash
set -euo pipefail

# Rewrites a findings file so it is safe to publish on a public repo. Only the
# categories below are kept: security, data_access, data_loss and any unknown
# category are removed. The free-text summary goes too, as it may mention them.

RESULT_PATH="${1:?Usage: $(basename "$0") <findings.json>}"

PUBLIC_CATEGORIES='[
  "correctness", "backward_compat", "cost",
  "architecture", "reuse", "tests", "performance", "error_handling", "stale_docs", "risk"
]'

FILTERED="$(jq -ce --argjson public "$PUBLIC_CATEGORIES" '
  {
    summary: "",
    findings: [.findings[] | select(type == "object" and (.category as $category | $public | index([$category])))]
  }
' "$RESULT_PATH" 2>/dev/null)" || {
  rm -f "$RESULT_PATH"
  echo "::error::Could not filter the findings, so nothing will be posted" >&2
  exit 1
}

printf '%s\n' "$FILTERED" >"$RESULT_PATH"
