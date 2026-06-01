#!/usr/bin/env bash
set -euo pipefail

NAMESPACE="${NAMESPACE:-resilient-reserve}"
POD="${POD:-cockroachdb-1}"
CHECK_FILE="${CHECK_FILE:-db/consistency-check.sql}"

echo "============================================================"
echo "Consistency Check"
echo "============================================================"
echo "Namespace : $NAMESPACE"
echo "Pod       : $POD"
echo "SQL file  : $CHECK_FILE"
echo "============================================================"

kubectl cp "$CHECK_FILE" "$NAMESPACE/$POD:/tmp/consistency-check.sql"

kubectl exec -it "$POD" -n "$NAMESPACE" -- \
  /cockroach/cockroach sql --insecure --file=/tmp/consistency-check.sql