#!/usr/bin/env bash
set -euo pipefail

NAMESPACE="${NAMESPACE:-resilient-reserve}"

echo "============================================================"
echo "Preflight Clock Check"
echo "============================================================"

echo "[1/5] WSL2 Ubuntu time:"
date -Ins

echo ""
echo "[2/5] Docker container time:"
docker run --rm alpine date -Ins

echo ""
echo "[3/5] Kubernetes temporary pod time:"
kubectl run time-check \
  --rm -i \
  --restart=Never \
  --image=busybox:1.36 \
  -- date -Iseconds

echo ""
echo "[4/5] CockroachDB pod times, concurrent check:"
TMP_DIR="$(mktemp -d)"

for p in cockroachdb-0 cockroachdb-1 cockroachdb-2; do
  (
    printf "%s " "$p"
    kubectl exec "$p" -n "$NAMESPACE" -- sh -c 'date +%s.%N'
  ) > "$TMP_DIR/$p.txt" &
done

wait

cat "$TMP_DIR"/cockroachdb-*.txt | sort

echo ""
echo "[5/5] CockroachDB node status:"
kubectl exec cockroachdb-0 -n "$NAMESPACE" -- \
  /cockroach/cockroach node status --insecure

echo ""
echo "============================================================"
echo "Interpretation"
echo "============================================================"
echo "- The CockroachDB pod times are collected concurrently."
echo "- A small difference is normal because kubectl exec has overhead."
echo "- If the pod timestamps differ by around 1 second or more, do not run demo."
echo "- If node status is not 3/3 is_live=true, do not run demo."
echo "============================================================"