# The Resilient Reserve

**Project ID:** 124  
**Category:** 13 - Cloud-Native Databases  
**Topic:** Chaos Engineering for DBs: The Resilient Reserve  
**Dataset:** Flight_Reservations  
**Student:** Lê Đình Bảo  

---

## 1. Project Overview

The Resilient Reserve là một đồ án cloud-native distributed database nhằm đánh giá khả năng phục hồi của hệ thống đặt vé máy bay khi một database pod bị lỗi trong lúc workload đang chạy.

Hệ thống sử dụng:

- CockroachDB distributed SQL cluster gồm 3 nodes.
- Node.js Reservation API.
- Kubernetes StatefulSet, Deployment, Service, PersistentVolumeClaim, và Job.
- Chaos Mesh để failure injection.
- Benchmark runner để đo availability, latency, throughput.
- SQL consistency checker để phát hiện overbooking hoặc corrupted seat counts.

Câu hỏi chính của đồ án là:

> Nếu một database pod bị kill trong khi users đang đặt flight seats, hệ thống có thể tự động recover và vẫn bảo toàn reservation consistency hay không?

---

## 2. Repository Guide

Repo này được tổ chức theo từng phần của deliverables và implementation.

```txt
resilient-reserve/
├── README.md
├── docs/
│   ├── proposal.md
│   ├── design-doc.md
│   ├── analysis-report.md
│   └── resilience-scorecard.md
├── k8s/
│   ├── namespace.yaml
│   ├── cockroachdb-service.yaml
│   ├── cockroachdb-statefulset.yaml
│   ├── reservation-api-deployment.yaml
│   ├── reservation-api-service.yaml
│   └── benchmark-job.yaml
├── chaos/
│   ├── pod-kill.yaml
│   ├── network-delay.yaml
│   └── network-partition.yaml
├── db/
│   ├── schema.sql
│   ├── seed.sql
│   └── consistency-check.sql
├── api/
│   ├── Dockerfile
│   ├── package.json
│   └── src/server.js
├── benchmark/
│   ├── Dockerfile
│   ├── package.json
│   ├── reserve-load-test.js
│   └── last-seat-race-test.js
├── results/
│   ├── baseline/
│   ├── pod-kill/
│   ├── network-delay/
│   └── network-partition/
└── video/
    └── demo-script.md
```

### 2.1 Folder Meaning

| Path | Vai trò |
|---|---|
| `README.md` | Hướng dẫn chính để hiểu, chạy và kiểm chứng project |
| `docs/proposal.md` | Project proposal theo template của môn học |
| `docs/design-doc.md` | 2-page design document mô tả kiến trúc và thiết kế kỹ thuật |
| `docs/analysis-report.md` | Analysis report liên hệ với lý thuyết distributed database của Özsu and Valduriez |
| `docs/resilience-scorecard.md` | Resilience Scorecard, điểm số và bằng chứng thí nghiệm |
| `k8s/` | Kubernetes manifests cho namespace, CockroachDB, API và benchmark Job |
| `chaos/` | Chaos Mesh manifests cho PodChaos, NetworkChaos |
| `db/` | Database schema, seed data và consistency checker |
| `api/` | Source code và Dockerfile của Reservation API |
| `benchmark/` | Benchmark scripts và Dockerfile của benchmark runner |
| `results/` | Kết quả benchmark, pod status, node status và consistency check |
| `video/` | Kịch bản quay video proof và link video demo nếu có |

---

## 3. System Architecture

```txt
Benchmark Runner Job
        |
        v
Reservation API Service
        |
        v
cockroachdb-public Service
        |
        v
CockroachDB StatefulSet
+----------------+   +----------------+   +----------------+
| cockroachdb-0  |   | cockroachdb-1  |   | cockroachdb-2  |
| PVC            |   | PVC            |   | PVC            |
+----------------+   +----------------+   +----------------+

Chaos Mesh:
- PodChaos kills one CockroachDB pod during the benchmark.
```

---

## 4. Tech Stack

| Layer | Technology |
|---|---|
| Database | CockroachDB v24.1.0 |
| Backend API | Node.js / Express |
| Database driver | PostgreSQL wire protocol via `pg` |
| Containerization | Docker |
| Orchestration | Kubernetes / kind |
| Failure injection | Chaos Mesh |
| Benchmarking | Custom Node.js benchmark runner |
| Storage | Kubernetes PersistentVolumeClaim |
| Metrics | Benchmark JSON, CockroachDB node status, consistency SQL checks |

---

## 5. Prerequisites

Môi trường sử dụng trong đồ án:

```txt
Windows 11 Home
Ubuntu WSL2
Docker Desktop WSL2 backend
kubectl
helm
kind
Node.js
npm
git
```

Các phiên bản đã kiểm tra:

```txt
Docker version 29.5.0
kubectl client v1.30.0
Helm v3.21.0
kind v0.23.0
Node v24.13.0
npm 11.6.2
git 2.43.0
```

---

## 6. Build Docker Images

### 6.1 Build Reservation API image

```bash
docker build -t resilient-reserve-api:1.3 ./api
kind load docker-image resilient-reserve-api:1.3 --name resilient-reserve
```

### 6.2 Build Benchmark image

```bash
docker build -t resilient-reserve-benchmark:1.0 -f benchmark/Dockerfile .
kind load docker-image resilient-reserve-benchmark:1.0 --name resilient-reserve
```

---

## 7. Deploy System

Apply Kubernetes manifests:

```bash
kubectl apply -f k8s/namespace.yaml
kubectl apply -f k8s/cockroachdb-service.yaml
kubectl apply -f k8s/cockroachdb-statefulset.yaml
kubectl apply -f k8s/reservation-api-service.yaml
kubectl apply -f k8s/reservation-api-deployment.yaml
```

Check pods:

```bash
kubectl get pods -n resilient-reserve -o wide
```

Expected database pods:

```txt
cockroachdb-0   1/1 Running
cockroachdb-1   1/1 Running
cockroachdb-2   1/1 Running
```

---

## 8. Load Database Schema and Seed Data

Copy and execute schema:

```bash
kubectl cp db/schema.sql resilient-reserve/cockroachdb-0:/tmp/schema.sql

kubectl exec -it cockroachdb-0 -n resilient-reserve -- \
  /cockroach/cockroach sql --insecure --file=/tmp/schema.sql
```

Copy and execute seed data:

```bash
kubectl cp db/seed.sql resilient-reserve/cockroachdb-0:/tmp/seed.sql

kubectl exec -it cockroachdb-0 -n resilient-reserve -- \
  /cockroach/cockroach sql --insecure --file=/tmp/seed.sql
```

---

## 9. Database Consistency Rules

Các business constraints quan trọng:

```sql
CHECK (available_seats >= 0)
CHECK (available_seats <= total_seats)
UNIQUE (flight_id, seat_no)
```

Consistency invariant chính:

```txt
total_seats = available_seats + confirmed_reservations
```

Consistency checker nằm tại:

```txt
db/consistency-check.sql
```

---

## 10. Run Final Pod Kill Experiment

Lệnh này chạy benchmark trước, đợi 5 giây, sau đó inject pod failure.

```bash
kubectl delete job benchmark-pod-kill -n resilient-reserve --ignore-not-found=true
kubectl delete -f chaos/pod-kill.yaml --ignore-not-found=true
kubectl delete podchaos --all -n resilient-reserve --ignore-not-found=true

kubectl apply -f k8s/benchmark-job.yaml

sleep 5

kubectl apply -f chaos/pod-kill.yaml

kubectl logs -n resilient-reserve -l app=benchmark-runner -f
```

Ở terminal khác, quan sát pod lifecycle:

```bash
kubectl get pods -n resilient-reserve -w
```

Expected behavior:

```txt
cockroachdb-X Terminating
cockroachdb-X Pending
cockroachdb-X ContainerCreating
cockroachdb-X Running
cockroachdb-X 1/1 Running
```

---

## 11. Clean Up Chaos

```bash
kubectl delete -f chaos/pod-kill.yaml --ignore-not-found=true
kubectl delete podchaos --all -n resilient-reserve --ignore-not-found=true
```

---

## 12. Verify Database Recovery

Check pod status:

```bash
kubectl get pods -n resilient-reserve -o wide
```

Check CockroachDB node status:

```bash
kubectl exec -it cockroachdb-1 -n resilient-reserve -- \
  /cockroach/cockroach node status --insecure
```

Expected result:

```txt
3 rows
is_available = true
is_live = true
```

---

## 13. Run Consistency Checker

Copy checker file:

```bash
kubectl cp db/consistency-check.sql resilient-reserve/cockroachdb-1:/tmp/consistency-check.sql
```

Run checker:

```bash
kubectl exec -it cockroachdb-1 -n resilient-reserve -- \
  /cockroach/cockroach sql --insecure --file=/tmp/consistency-check.sql
```

Expected result:

```txt
0 rows
0 rows
0 rows
0 rows
```

Meaning:

- Không có `available_seats < 0`.
- Không có `available_seats > total_seats`.
- Không có duplicate confirmed seat.
- Không có mismatch giữa `total_seats`, `available_seats` và confirmed reservations.

---

## 14. Final Result Summary

Final Pod Kill experiment đạt được:

| Metric | Value |
|---|---:|
| Total requests | 1500 |
| Successful requests | 1500 |
| Failed requests | 0 |
| Success rate | 100% |
| Average latency | 131.25 ms |
| P95 latency | 364.35 ms |
| P99 latency | 734.66 ms |
| Throughput | 7.88 TPS |

Post-chaos result:

- 3/3 CockroachDB nodes live sau recovery.
- 0 consistency violations.
- StatefulSet tự động recreate database pod bị kill.
- PVC giữ dữ liệu sau pod recreation.

---

## 15. Evidence Files

Các bằng chứng final nằm trong:

```txt
results/pod-kill/pod-kill-final-job-result.txt
results/pod-kill/pods-after-pod-kill-final.txt
results/pod-kill/cockroach-node-status-after-pod-kill-final.txt
results/pod-kill/consistency-check-after-pod-kill-final.txt
```

---

## 16. Final Submission Materials

Các tài liệu nộp bài nằm trong repo:

| Deliverable | File |
|---|---|
| Project proposal | `docs/proposal.md` |
| 2-page design document | `docs/design-doc.md` |
| Analysis report | `docs/analysis-report.md` |
| Resilience Scorecard | `docs/resilience-scorecard.md` |
| Proof video script | `video/demo-script.md` |
| Proof video link | `video/demo-link.txt` nếu có |
| Final experiment results | `results/pod-kill/` |

---

## 17. Notes and Troubleshooting

### Port-forward noise

Benchmark không nên chạy qua `kubectl port-forward` trong chaos experiment, vì port-forward có thể bị đứt khi pod restart. Project sử dụng Kubernetes Job để benchmark chạy bên trong cluster.

### Sold out noise

Benchmark phải dùng flight còn đủ `available_seats`. Nếu không, kết quả có thể bị nhiễu bởi lỗi `409 Sold out`.

### Clock offset

Trong môi trường Docker Desktop + WSL2 + kind, CockroachDB có thể nhạy với clock offset. StatefulSet đã dùng:

```txt
--max-offset=1500ms
```

để giảm lỗi clock skew trong local environment.