#!/usr/bin/env bash
set -euo pipefail

# ============================================================
# Random Pod Kill Recovery Measurement
# Project: The Resilient Reserve
#
# Purpose:
# - Keep Chaos Mesh PodChaos mode: one.
# - Let Chaos Mesh randomly kill one CockroachDB pod.
# - Detect which pod was killed.
# - Measure:
#   1. Chaos apply timestamp
#   2. Kill detection timestamp
#   3. Kubernetes pod Ready timestamp
#   4. CockroachDB 3-live-nodes timestamp
# - Save all evidence into results/pod-kill/.
# ============================================================

NAMESPACE="${NAMESPACE:-resilient-reserve}"
APP_LABEL="${APP_LABEL:-cockroachdb}"
CHAOS_FILE="${CHAOS_FILE:-chaos/pod-kill.yaml}"
RESULT_DIR="${RESULT_DIR:-results/pod-kill}"
TIMEOUT_SEC="${TIMEOUT_SEC:-240}"
EXPECTED_LIVE_NODES="${EXPECTED_LIVE_NODES:-3}"
POLL_INTERVAL_SEC="${POLL_INTERVAL_SEC:-5}"

mkdir -p "$RESULT_DIR"

RUN_ID="$(date +%Y%m%d-%H%M%S)"
RESULT_FILE="$RESULT_DIR/recovery-time-random-pod-kill-$RUN_ID.txt"
PODS_BEFORE_FILE="$RESULT_DIR/pods-before-random-pod-kill-$RUN_ID.txt"
PODS_AFTER_FILE="$RESULT_DIR/pods-after-random-pod-kill-$RUN_ID.txt"
NODE_STATUS_FILE="$RESULT_DIR/node-status-after-random-pod-kill-$RUN_ID.txt"

now_ms() {
  date +%s%3N
}

iso_now() {
  date -Iseconds
}

ms_to_sec() {
  awk "BEGIN { printf \"%.3f\", $1 / 1000 }"
}

section() {
  echo ""
  echo "============================================================"
  echo "$1"
  echo "============================================================"
}

subsection() {
  echo ""
  echo "------------------------------------------------------------"
  echo "$1"
  echo "------------------------------------------------------------"
}

get_pods_by_label() {
  kubectl get pods -n "$NAMESPACE" -l "app=$APP_LABEL" \
    -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}'
}

get_pod_uid() {
  local pod="$1"
  kubectl get pod "$pod" -n "$NAMESPACE" -o jsonpath='{.metadata.uid}' 2>/dev/null || true
}

get_pod_start_time() {
  local pod="$1"
  kubectl get pod "$pod" -n "$NAMESPACE" -o jsonpath='{.status.startTime}' 2>/dev/null || true
}

get_pod_phase() {
  local pod="$1"
  kubectl get pod "$pod" -n "$NAMESPACE" -o jsonpath='{.status.phase}' 2>/dev/null || true
}

get_pod_ready() {
  local pod="$1"
  kubectl get pod "$pod" -n "$NAMESPACE" -o jsonpath='{.status.containerStatuses[0].ready}' 2>/dev/null || true
}

get_pod_deletion_timestamp() {
  local pod="$1"
  kubectl get pod "$pod" -n "$NAMESPACE" -o jsonpath='{.metadata.deletionTimestamp}' 2>/dev/null || true
}

get_live_node_count() {
  local sql_pod="$1"

  kubectl exec "$sql_pod" -n "$NAMESPACE" -- \
    /cockroach/cockroach node status --insecure --format=tsv 2>/dev/null \
    | awk -F '\t' -v expected="$EXPECTED_LIVE_NODES" '
        NR > 1 && $NF == "true" { count++ }
        END { print count + 0 }
      '
}

get_available_and_live_node_count() {
  local sql_pod="$1"

  kubectl exec "$sql_pod" -n "$NAMESPACE" -- \
    /cockroach/cockroach node status --insecure --format=tsv 2>/dev/null \
    | awk -F '\t' '
        NR > 1 && $(NF-1) == "true" && $NF == "true" { count++ }
        END { print count + 0 }
      '
}

wait_for_cockroach_live_nodes() {
  local sql_pod="$1"
  local timeout_sec="$2"
  local deadline=$(( $(date +%s) + timeout_sec ))

  section "[6/10] Waiting for CockroachDB cluster to report $EXPECTED_LIVE_NODES live nodes"

  while true; do
    if [ "$(date +%s)" -gt "$deadline" ]; then
      echo "WARNING: Timed out waiting for $EXPECTED_LIVE_NODES CockroachDB live nodes."
      return 1
    fi

    local live_count
    local available_live_count

    live_count="$(get_live_node_count "$sql_pod" || echo 0)"
    available_live_count="$(get_available_and_live_node_count "$sql_pod" || echo 0)"

    echo "Current CockroachDB live nodes: $live_count/$EXPECTED_LIVE_NODES"
    echo "Current available + live nodes: $available_live_count/$EXPECTED_LIVE_NODES"

    if [ "$live_count" -ge "$EXPECTED_LIVE_NODES" ] && [ "$available_live_count" -ge "$EXPECTED_LIVE_NODES" ]; then
      echo "CockroachDB cluster reports $EXPECTED_LIVE_NODES available and live nodes."
      return 0
    fi

    sleep "$POLL_INTERVAL_SEC"
  done
}

cleanup_chaos() {
  kubectl delete -f "$CHAOS_FILE" --ignore-not-found=true >/dev/null 2>&1 || true
  kubectl delete podchaos --all -n "$NAMESPACE" --ignore-not-found=true >/dev/null 2>&1 || true
}

section "Random Pod Kill Recovery Measurement"
echo "Namespace            : $NAMESPACE"
echo "App label            : $APP_LABEL"
echo "Chaos file           : $CHAOS_FILE"
echo "Result file          : $RESULT_FILE"
echo "Timeout seconds      : $TIMEOUT_SEC"
echo "Expected live nodes  : $EXPECTED_LIVE_NODES"
echo "Poll interval        : $POLL_INTERVAL_SEC sec"

section "[1/10] Checking CockroachDB pods before chaos"
kubectl get pods -n "$NAMESPACE" -l "app=$APP_LABEL" -o wide | tee "$PODS_BEFORE_FILE"

PODS="$(get_pods_by_label)"

if [ -z "$PODS" ]; then
  echo "ERROR: No pods found with label app=$APP_LABEL in namespace $NAMESPACE"
  exit 1
fi

declare -A OLD_UIDS
declare -A OLD_START_TIMES

for POD in $PODS; do
  OLD_UIDS["$POD"]="$(get_pod_uid "$POD")"
  OLD_START_TIMES["$POD"]="$(get_pod_start_time "$POD")"
done

subsection "Initial pod identities"
for POD in $PODS; do
  echo "- $POD"
  echo "  old_uid   : ${OLD_UIDS[$POD]}"
  echo "  old_start : ${OLD_START_TIMES[$POD]}"
done

section "[2/10] Cleaning old PodChaos objects"
cleanup_chaos
echo "Old PodChaos objects cleaned."

section "[3/10] Applying random PodChaos"
CHAOS_APPLY_MS="$(now_ms)"
CHAOS_APPLY_ISO="$(iso_now)"

kubectl apply -f "$CHAOS_FILE"

echo "Chaos applied at: $CHAOS_APPLY_ISO"

section "[4/10] Detecting which CockroachDB pod is killed"

KILLED_POD=""
KILL_DETECTED_MS=""
KILL_DETECTED_ISO=""
DETECTION_REASON=""

DEADLINE=$(( $(date +%s) + TIMEOUT_SEC ))

while true; do
  CURRENT_TIME="$(date +%s)"

  if [ "$CURRENT_TIME" -gt "$DEADLINE" ]; then
    echo "ERROR: Timed out while detecting killed pod."
    cleanup_chaos
    exit 1
  fi

  for POD in $PODS; do
    if ! kubectl get pod "$POD" -n "$NAMESPACE" >/dev/null 2>&1; then
      KILLED_POD="$POD"
      KILL_DETECTED_MS="$(now_ms)"
      KILL_DETECTED_ISO="$(iso_now)"
      DETECTION_REASON="pod temporarily not found"
      break
    fi

    CURRENT_UID="$(get_pod_uid "$POD")"
    DELETION_TS="$(get_pod_deletion_timestamp "$POD")"
    CURRENT_PHASE="$(get_pod_phase "$POD")"
    CURRENT_READY="$(get_pod_ready "$POD")"

    if [ -n "$DELETION_TS" ]; then
      KILLED_POD="$POD"
      KILL_DETECTED_MS="$(now_ms)"
      KILL_DETECTED_ISO="$(iso_now)"
      DETECTION_REASON="deletionTimestamp=$DELETION_TS"
      break
    fi

    if [ -n "$CURRENT_UID" ] && [ "$CURRENT_UID" != "${OLD_UIDS[$POD]}" ]; then
      KILLED_POD="$POD"
      KILL_DETECTED_MS="$(now_ms)"
      KILL_DETECTED_ISO="$(iso_now)"
      DETECTION_REASON="pod UID changed from ${OLD_UIDS[$POD]} to $CURRENT_UID"
      break
    fi

    echo "Waiting... $POD phase=$CURRENT_PHASE ready=$CURRENT_READY uid=$CURRENT_UID"
  done

  if [ -n "$KILLED_POD" ]; then
    echo ""
    echo "Killed pod detected : $KILLED_POD"
    echo "Detection reason    : $DETECTION_REASON"
    echo "Detected at         : $KILL_DETECTED_ISO"
    break
  fi

  sleep 1
done

section "[5/10] Waiting for killed pod to become Kubernetes Ready"

kubectl wait --for=condition=Ready "pod/$KILLED_POD" -n "$NAMESPACE" --timeout="${TIMEOUT_SEC}s"

POD_READY_MS="$(now_ms)"
POD_READY_ISO="$(iso_now)"

NEW_UID="$(get_pod_uid "$KILLED_POD")"
NEW_START_TIME="$(get_pod_start_time "$KILLED_POD")"

POD_RECOVERY_FROM_KILL_MS=$((POD_READY_MS - KILL_DETECTED_MS))
POD_RECOVERY_FROM_APPLY_MS=$((POD_READY_MS - CHAOS_APPLY_MS))

POD_RECOVERY_FROM_KILL_SEC="$(ms_to_sec "$POD_RECOVERY_FROM_KILL_MS")"
POD_RECOVERY_FROM_APPLY_SEC="$(ms_to_sec "$POD_RECOVERY_FROM_APPLY_MS")"

echo "Pod Ready detected at        : $POD_READY_ISO"
echo "Pod recovery from kill       : $POD_RECOVERY_FROM_KILL_SEC sec"
echo "Pod recovery from chaos apply: $POD_RECOVERY_FROM_APPLY_SEC sec"

DB_LIVE_WAIT_START_MS="$(now_ms)"
DB_LIVE_WAIT_START_ISO="$(iso_now)"

if wait_for_cockroach_live_nodes "$KILLED_POD" "$TIMEOUT_SEC"; then
  DB_LIVE_STATUS="PASS"
else
  DB_LIVE_STATUS="WARN_TIMEOUT"
fi

DB_LIVE_MS="$(now_ms)"
DB_LIVE_ISO="$(iso_now)"

DB_LIVE_FROM_KILL_MS=$((DB_LIVE_MS - KILL_DETECTED_MS))
DB_LIVE_FROM_APPLY_MS=$((DB_LIVE_MS - CHAOS_APPLY_MS))
DB_LIVE_AFTER_POD_READY_MS=$((DB_LIVE_MS - POD_READY_MS))

DB_LIVE_FROM_KILL_SEC="$(ms_to_sec "$DB_LIVE_FROM_KILL_MS")"
DB_LIVE_FROM_APPLY_SEC="$(ms_to_sec "$DB_LIVE_FROM_APPLY_MS")"
DB_LIVE_AFTER_POD_READY_SEC="$(ms_to_sec "$DB_LIVE_AFTER_POD_READY_MS")"

section "[7/10] Collecting final Kubernetes pod status"
PODS_AFTER="$(kubectl get pods -n "$NAMESPACE" -o wide)"
echo "$PODS_AFTER" | tee "$PODS_AFTER_FILE"

section "[8/10] Collecting final CockroachDB node status"
NODE_STATUS="$(kubectl exec "$KILLED_POD" -n "$NAMESPACE" -- /cockroach/cockroach node status --insecure || true)"
echo "$NODE_STATUS" | tee "$NODE_STATUS_FILE"

FINAL_LIVE_COUNT="$(get_live_node_count "$KILLED_POD" || echo 0)"
FINAL_AVAILABLE_LIVE_COUNT="$(get_available_and_live_node_count "$KILLED_POD" || echo 0)"

if [ "$FINAL_LIVE_COUNT" -ge "$EXPECTED_LIVE_NODES" ] && [ "$FINAL_AVAILABLE_LIVE_COUNT" -ge "$EXPECTED_LIVE_NODES" ]; then
  FINAL_VERDICT="PASS"
else
  FINAL_VERDICT="WARN_CLUSTER_NOT_FULLY_LIVE"
fi

section "[9/10] Writing result file"

{
  echo "============================================================"
  echo "Random Pod Kill Recovery Measurement"
  echo "============================================================"
  echo "Experiment name                 : random-pod-kill-recovery-measurement"
  echo "Namespace                       : $NAMESPACE"
  echo "App label                       : $APP_LABEL"
  echo "Chaos file                      : $CHAOS_FILE"
  echo "Chaos mode                      : random one pod selected by Chaos Mesh"
  echo ""
  echo "Final verdict                   : $FINAL_VERDICT"
  echo "DB live wait status             : $DB_LIVE_STATUS"
  echo ""
  echo "Killed pod                      : $KILLED_POD"
  echo "Detection reason                : $DETECTION_REASON"
  echo ""
  echo "Old pod UID                     : ${OLD_UIDS[$KILLED_POD]}"
  echo "Old pod start time              : ${OLD_START_TIMES[$KILLED_POD]}"
  echo "New pod UID                     : $NEW_UID"
  echo "New pod start time              : $NEW_START_TIME"
  echo ""
  echo "Chaos applied at ISO            : $CHAOS_APPLY_ISO"
  echo "Kill detected at ISO            : $KILL_DETECTED_ISO"
  echo "Pod Ready detected at ISO       : $POD_READY_ISO"
  echo "DB live detected at ISO         : $DB_LIVE_ISO"
  echo ""
  echo "Pod recovery from kill          : $POD_RECOVERY_FROM_KILL_SEC sec"
  echo "Pod recovery from chaos apply   : $POD_RECOVERY_FROM_APPLY_SEC sec"
  echo "DB live recovery from kill      : $DB_LIVE_FROM_KILL_SEC sec"
  echo "DB live recovery from apply     : $DB_LIVE_FROM_APPLY_SEC sec"
  echo "DB live after pod Ready         : $DB_LIVE_AFTER_POD_READY_SEC sec"
  echo ""
  echo "Final live node count           : $FINAL_LIVE_COUNT/$EXPECTED_LIVE_NODES"
  echo "Final available+live node count : $FINAL_AVAILABLE_LIVE_COUNT/$EXPECTED_LIVE_NODES"
  echo ""
  echo "Interpretation:"
  echo "- Pod recovery measures when Kubernetes recreates the killed pod and marks it Ready."
  echo "- DB live recovery measures when CockroachDB node status reports all expected nodes as live."
  echo "- DB live recovery is stricter than Kubernetes pod recovery and is the better metric for database self-healing."
  echo ""
  echo "============================================================"
  echo "All initial pod UIDs"
  echo "============================================================"
  for POD in $PODS; do
    echo "$POD old_uid=${OLD_UIDS[$POD]} old_start=${OLD_START_TIMES[$POD]}"
  done
  echo ""
  echo "============================================================"
  echo "Pods after recovery"
  echo "============================================================"
  echo "$PODS_AFTER"
  echo ""
  echo "============================================================"
  echo "CockroachDB node status after recovery"
  echo "============================================================"
  echo "$NODE_STATUS"
} | tee "$RESULT_FILE"

section "[10/10] Cleaning PodChaos"
cleanup_chaos

section "Measurement completed"
echo "Final verdict                  : $FINAL_VERDICT"
echo "Killed pod                     : $KILLED_POD"
echo "Pod recovery from kill         : $POD_RECOVERY_FROM_KILL_SEC sec"
echo "Pod recovery from chaos apply  : $POD_RECOVERY_FROM_APPLY_SEC sec"
echo "DB live recovery from kill     : $DB_LIVE_FROM_KILL_SEC sec"
echo "DB live recovery from apply    : $DB_LIVE_FROM_APPLY_SEC sec"
echo "DB live after pod Ready        : $DB_LIVE_AFTER_POD_READY_SEC sec"
echo "Final live node count          : $FINAL_LIVE_COUNT/$EXPECTED_LIVE_NODES"
echo "Result saved to                : $RESULT_FILE"
echo "Pods before saved to           : $PODS_BEFORE_FILE"
echo "Pods after saved to            : $PODS_AFTER_FILE"
echo "Node status saved to           : $NODE_STATUS_FILE"