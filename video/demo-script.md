# Demo Video Script

## Project

**The Resilient Reserve**  
**Project ID:** 124  
**Category:** 13 - Cloud-Native Databases  
**Student:** Lê Đình Bảo  

Target duration: 3-5 minutes.

---

## 0:00 - 0:30 Introduction

Say:

```txt
Hello, my name is Lê Đình Bảo. This is project 124: Chaos Engineering for DBs - The Resilient Reserve.

The goal of this project is to test whether a distributed flight reservation database can recover automatically and preserve consistency when a database pod is killed during active workload.
```

Show:

```bash
pwd
ls
```

---

## 0:30 - 1:00 Show Kubernetes Cluster

Command:

```bash
kubectl get pods -n resilient-reserve -o wide
```

Say:

```txt
The system runs on Kubernetes. It has three CockroachDB pods, two Reservation API pods, and the benchmark runs as a Kubernetes Job.
```

Command:

```bash
kubectl get pvc -n resilient-reserve
```

Say:

```txt
Each CockroachDB pod has a persistent volume, so data is preserved after pod restart.
```

---

## 1:00 - 1:30 Show Benchmark and Chaos Configuration

Command:

```bash
cat k8s/benchmark-job.yaml
```

Say:

```txt
The benchmark runs inside the Kubernetes cluster. It sends 1500 reservation requests to flight VNPODKILLJOB7 with concurrency 1.
```

Command:

```bash
cat chaos/pod-kill.yaml
```

Say:

```txt
Chaos Mesh PodChaos is configured to kill one CockroachDB pod.
```

---

## 1:30 - 2:50 Run Final Pod Kill Experiment

Command:

```bash
kubectl delete job benchmark-pod-kill -n resilient-reserve --ignore-not-found=true
kubectl delete -f chaos/pod-kill.yaml --ignore-not-found=true
kubectl delete podchaos --all -n resilient-reserve --ignore-not-found=true

kubectl apply -f k8s/benchmark-job.yaml

sleep 5

kubectl apply -f chaos/pod-kill.yaml

kubectl logs -n resilient-reserve -l app=benchmark-runner -f
```

In another terminal:

```bash
kubectl get pods -n resilient-reserve -w
```

Say:

```txt
The benchmark starts first. After 5 seconds, Chaos Mesh kills one CockroachDB pod. Kubernetes StatefulSet then recreates the failed pod.
```

Point out:

```txt
cockroachdb-X Terminating
cockroachdb-X Pending
cockroachdb-X ContainerCreating
cockroachdb-X Running
cockroachdb-X 1/1 Running
```

---

## 2:50 - 3:30 Show Benchmark Result

Show the benchmark JSON.

Say:

```txt
The final benchmark result shows 1500 successful requests out of 1500 total requests. The success rate is 100 percent, and there are no failed requests.
```

Mention metrics:

```txt
Average latency is 131.25 milliseconds.
P95 latency is 364.35 milliseconds.
P99 latency is 734.66 milliseconds.
Throughput is 7.88 transactions per second.
```

---

## 3:30 - 4:15 Show Database Recovery

Command:

```bash
kubectl get pods -n resilient-reserve -o wide
```

Say:

```txt
After the experiment, all three CockroachDB pods are Running.
```

Command:

```bash
kubectl exec -it cockroachdb-1 -n resilient-reserve -- \
  /cockroach/cockroach node status --insecure
```

Say:

```txt
CockroachDB node status shows all three nodes as available and live.
```

---

## 4:15 - 4:50 Show Consistency Check

Command:

```bash
kubectl cp db/consistency-check.sql resilient-reserve/cockroachdb-1:/tmp/consistency-check.sql

kubectl exec -it cockroachdb-1 -n resilient-reserve -- \
  /cockroach/cockroach sql --insecure --file=/tmp/consistency-check.sql
```

Say:

```txt
The consistency checker returns zero rows for all checks. This means there is no negative available seat count, no seat count overflow, no duplicate confirmed seat, and no mismatch between total seats and confirmed reservations.
```

---

## 4:50 - 5:00 Conclusion

Say:

```txt
This experiment passed. The system maintained availability during the pod failure, recovered automatically through Kubernetes StatefulSet self-healing, and preserved all reservation consistency constraints.
```
