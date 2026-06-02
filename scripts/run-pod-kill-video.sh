#!/usr/bin/env bash
set -euo pipefail

NAMESPACE="${NAMESPACE:-resilient-reserve}"
JOB_FILE="${JOB_FILE:-k8s/benchmark-job.yaml}"
JOB_NAME="${JOB_NAME:-benchmark-pod-kill}"
CHAOS_FILE="${CHAOS_FILE:-chaos/pod-kill.yaml}"
RESULT_DIR="${RESULT_DIR:-results/pod-kill}"
SLEEP_BEFORE_CHAOS="${SLEEP_BEFORE_CHAOS:-5}"
BENCHMARK_TIMEOUT="${BENCHMARK_TIMEOUT:-900s}"

RUN_ID="$(date +%Y%m%d-%H%M%S)"
BENCHMARK_LOG="$RESULT_DIR/benchmark-video-$RUN_ID.txt"
PODS_LOG="$RESULT_DIR/pods-after-video-$RUN_ID.txt"
NODE_STATUS_LOG="$RESULT_DIR/node-status-after-video-$RUN_ID.txt"
CONSISTENCY_LOG="$RESULT_DIR/consistency-after-video-$RUN_ID.txt"

echo "============================================================"
echo "Pod Kill Video Experiment"
echo "============================================================"
echo "Namespace          : $NAMESPACE"
echo "Job file           : $JOB_FILE"
echo "Job name           : $JOB_NAME"
echo "Chaos file         : $CHAOS_FILE"
echo "Result dir         : $RESULT_DIR"
echo "Sleep before chaos : $SLEEP_BEFORE_CHAOS sec"
echo "============================================================"

echo "[1/8] Resetting previous benchmark Job and PodChaos if they exist..."
kubectl delete job "$JOB_NAME" -n "$NAMESPACE" --ignore-not-found=true
kubectl delete -f "$CHAOS_FILE" --ignore-not-found=true >/dev/null 2>&1 || true
kubectl delete podchaos --all -n "$NAMESPACE" --ignore-not-found=true >/dev/null 2>&1 || true

echo "[2/8] Checking pods before experiment..."
kubectl get pods -n "$NAMESPACE" -o wide

echo "[3/8] Starting benchmark Job..."
kubectl apply -f "$JOB_FILE"

echo "[4/8] Waiting $SLEEP_BEFORE_CHAOS seconds before injecting chaos..."
sleep "$SLEEP_BEFORE_CHAOS"

echo "[5/8] Applying PodChaos..."
kubectl apply -f "$CHAOS_FILE"

echo "[6/8] Waiting for benchmark Job to complete..."
kubectl wait --for=condition=complete "job/$JOB_NAME" -n "$NAMESPACE" --timeout="$BENCHMARK_TIMEOUT"

echo "[7/8] Saving benchmark and cluster status..."
kubectl logs -n "$NAMESPACE" "job/$JOB_NAME" --tail=-1 > "$BENCHMARK_LOG"
kubectl get pods -n "$NAMESPACE" -o wide > "$PODS_LOG"

kubectl exec cockroachdb-1 -n "$NAMESPACE" -- \
  /cockroach/cockroach node status --insecure \
  > "$NODE_STATUS_LOG" || true

echo "[8/8] Running consistency checker..."
NAMESPACE="$NAMESPACE" POD="cockroachdb-1" CHECK_FILE="db/consistency-check.sql" \
  scripts/check-consistency.sh | tee "$CONSISTENCY_LOG"

echo "Cleaning PodChaos after experiment..."
kubectl delete -f "$CHAOS_FILE" --ignore-not-found=true >/dev/null 2>&1 || true
kubectl delete podchaos --all -n "$NAMESPACE" --ignore-not-found=true >/dev/null 2>&1 || true

echo "============================================================"
echo "Experiment completed."
echo "Benchmark log   : $BENCHMARK_LOG"
echo "Pods log        : $PODS_LOG"
echo "Node status log : $NODE_STATUS_LOG"
echo "Consistency log : $CONSISTENCY_LOG"
echo "============================================================"

echo ""
echo "Benchmark result:"
cat "$BENCHMARK_LOG"

echo ""
echo "Consistency result:"
cat "$CONSISTENCY_LOG"

