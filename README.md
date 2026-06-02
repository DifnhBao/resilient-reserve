# The Resilient Reserve

Chaos Engineering for Cloud-Native Distributed Database  
Project ID 124 — Category 13: Cloud-Native Databases

## 1. Tổng quan

The Resilient Reserve là đồ án đánh giá khả năng phục hồi của CockroachDB distributed database trên Kubernetes. Hệ thống mô phỏng bài toán đặt vé máy bay với dataset `Flight_Reservations`, triển khai CockroachDB 3-node cluster, Reservation API, benchmark runner và Chaos Mesh PodChaos.

Mục tiêu chính:

- Inject pod failure vào CockroachDB cluster.
- Quan sát Kubernetes/CockroachDB self-healing.
- Đo availability, latency, throughput và recovery time.
- Kiểm tra database consistency sau failure.
- Lập Resilience Scorecard.

## 2. Kiến trúc

```txt
Benchmark Job
    |
    | HTTP
    v
Reservation API
    |
    | SQL
    v
CockroachDB Public Service
    |
    v
CockroachDB StatefulSet
  ├── cockroachdb-0
  ├── cockroachdb-1
  └── cockroachdb-2

Chaos Mesh PodChaos
    |
    v
Randomly kill one CockroachDB pod
```

## 3. Cấu trúc thư mục

```txt
resilient-reserve/
├── api/          Reservation API source code and Dockerfile
├── benchmark/    Benchmark scripts and benchmark Dockerfile
├── chaos/        Chaos Mesh PodChaos manifest
├── db/           Schema, seed data, consistency checker
├── k8s/          Kubernetes manifests
├── results/      Final experiment evidence
└── scripts/      Automation scripts for demo/check/recovery
```

## 4. Thành phần chính

| Component                                     | Description                                          |
| --------------------------------------------- | ---------------------------------------------------- |
| `api/src/server.js`                           | Reservation API                                      |
| `benchmark/reserve-load-test.js`              | Load test for reservation workload                   |
| `benchmark/last-seat-race-test.js`            | Race test for duplicate-seat prevention              |
| `db/consistency-check.sql`                    | Core seat-inventory consistency checker              |
| `chaos/pod-kill.yaml`                         | Chaos Mesh PodChaos manifest                         |
| `scripts/run-pod-kill-video.sh`               | Runs workload while injecting pod failure            |
| `scripts/measure-random-pod-kill-recovery.sh` | Measures Kubernetes and DB-level recovery time       |
| `scripts/preflight-clock-check.sh`            | Checks clock and CockroachDB node status before demo |
| `scripts/check-consistency.sh`                | Executes consistency checker                         |

## 5. Điều kiện tiên quyết

Công cụ cần thiết:

- Docker Engine
- Kubernetes/kind
- kubectl
- helm
- Chaos Mesh
- Node.js/npm 
- Bash shell

Môi trường được thử nghiệm:

```txt
Windows 11 + WSL2 Ubuntu
Docker Engine inside WSL2
kind Kubernetes cluster
CockroachDB v24.1.0
```
## 6. Tạo kind cluster

Nếu chưa có Kubernetes cluster, tạo kind cluster tên `resilient-reserve`:

```bash
kind create cluster --name resilient-reserve
kubectl cluster-info --context kind-resilient-reserve
```
Sau đó kiểm tra:

```bash
kubectl get nodes
```

## 7. Build Docker Images

Trước khi apply Kubernetes manifests, cần build Docker images và load chúng vào kind cluster. Nếu bỏ qua bước này, các pod có thể không pull được image trong môi trường local kind.

### 7.1. Build Reservation API image

```bash
docker build -t resilient-reserve-api:1.3 ./api
kind load docker-image resilient-reserve-api:1.3 --name resilient-reserve
```

### 7.2. Xây dựng Benchmark image

```bash
docker build -t resilient-reserve-benchmark:1.1 -f benchmark/Dockerfile .
kind load docker-image resilient-reserve-benchmark:1.1 --name resilient-reserve
```

## 8. Triển khai hệ thống

Apply Kubernetes resources:

```bash
kubectl apply -f k8s/namespace.yaml
kubectl apply -f k8s/cockroachdb-service.yaml
kubectl apply -f k8s/cockroachdb-statefulset.yaml
kubectl apply -f k8s/reservation-api-deployment.yaml
kubectl apply -f k8s/reservation-api-service.yaml
```

Kiểm tra pods:

```bash
kubectl get pods -n resilient-reserve -o wide
```

Kết quả kỳ vọng:

```txt
cockroachdb-0        1/1 Running
cockroachdb-1        1/1 Running
cockroachdb-2        1/1 Running
reservation-api-*    1/1 Running
```

## 9. Khởi tạo Database

Apply schema and seed data:

```bash
kubectl cp db/schema.sql resilient-reserve/cockroachdb-0:/tmp/schema.sql
kubectl cp db/seed.sql resilient-reserve/cockroachdb-0:/tmp/seed.sql

kubectl exec -it cockroachdb-0 -n resilient-reserve --   /cockroach/cockroach sql --insecure --file=/tmp/schema.sql

kubectl exec -it cockroachdb-0 -n resilient-reserve --   /cockroach/cockroach sql --insecure --file=/tmp/seed.sql
```

## 10. Chuẩn bị Demo Flights

Tạo sẵn các chuyến bay dành cho việc quay video/demo:

```bash
kubectl cp db/prepare-video-demo-flights.sql resilient-reserve/cockroachdb-0:/tmp/prepare-video-demo-flights.sql

kubectl exec -it cockroachdb-0 -n resilient-reserve --   /cockroach/cockroach sql --insecure --file=/tmp/prepare-video-demo-flights.sql
```

Kiểm tra consistency:

```bash
scripts/check-consistency.sh
```

Kỳ vọng: Tất cả 4 checks return `0 rows`.

## 11. Kiểm tra tiền khởi động trước thí nghiệm

Chạy:

```bash
scripts/preflight-clock-check.sh
scripts/check-consistency.sh
```

Chỉ tiến hành thí nghiệm nếu:

- CockroachDB pod clocks are close.
- Node status shows 3/3 `is_live=true`.
- Consistency checker returns 0 rows.
- No old PodChaos exists.

## 12. Chạy thí nghiệm với kịch bản kill pod

Cấu hình `k8s/benchmark-job.yaml`:

```yaml
- name: EXPERIMENT
  value: "pod-kill-rehearsal"
- name: TOTAL_REQUESTS
  value: "300"
- name: CONCURRENCY
  value: "1"
- name: FLIGHT_NO
  value: "VNREHEARSAL2"
- name: HTTP_TIMEOUT_MS
  value: "10000"
```

Run:

```bash
scripts/run-pod-kill-video.sh
```

Tập lệnh này đặt lại các Job/PodChaos cũ nếu chúng tồn tại, khởi chạy benchmark Job, chờ 5 giây, áp dụng PodChaos, lưu log và chạy bộ kiểm tra tính nhất quán dữ liệu.

Mở một terminal khác, quan sát pod lifecycle:

```bash
kubectl get pods -n resilient-reserve -w
```

Kết quả kỳ vọng:

```txt
cockroachdb-X Terminating
cockroachdb-X Pending
cockroachdb-X ContainerCreating
cockroachdb-X Running
cockroachdb-X 1/1 Running
```

## 13. Đo thời gian phục hồi sau sự cố

Chạy:

```bash
NAMESPACE=resilient-reserve APP_LABEL=cockroachdb CHAOS_FILE=chaos/pod-kill.yaml RESULT_DIR=results/pod-kill EXPECTED_LIVE_NODES=3 TIMEOUT_SEC=300 scripts/measure-random-pod-kill-recovery.sh
```

Kỳ vọng:

```txt
Final verdict: PASS
DB live wait status: PASS
Final live node count: 3/3
Final available+live node count: 3/3
```

## 14. Consistency Checker

Chạy:

```bash
scripts/check-consistency.sh
```

Bộ kiểm tra xác minh rằng:

1. `available_seats` không có giá trị âm.
2. `available_seats` không lớn hơn `total_seats`.
3. Không có ghế đã xác nhận nào bị trùng lặp.
4. `total_seats = available_seats + confirmed_reservations`.

Kết quả kỳ vọng: tất cả các truy vấn kiểm tra đều trả về `0 rows`.

## 15. Bằng chứng thực nghiệm cuối cùng

Final results are stored in:

```txt
results/baseline/
results/pod-kill/
```

Important files:

```txt
results/baseline/preflight-clock-check-before-rehearsal.txt
results/baseline/node-status-before-rehearsal.txt
results/baseline/consistency-before-rehearsal.txt

results/pod-kill/benchmark-video-*.txt
results/pod-kill/pods-after-video-*.txt
results/pod-kill/node-status-after-video-*.txt
results/pod-kill/consistency-after-video-*.txt
results/pod-kill/recovery-time-random-pod-kill-*.txt
```

## 16. Kết quả cuối cùng

Workload under Pod Kill:

```txt
total_requests = 300
success = 298
failed = 2
success_rate = 99.33%
error = 57P01 server is shutting down
consistency = 0 violations
```

Recovery measurement:

```txt
Final verdict = PASS
DB live recovery from apply = 30.388 sec
Final live node count = 3/3
Final available+live node count = 3/3
```

## 17. Kết luận

The Resilient Reserve minh họa khả năng self-healing của cloud-native database khi xảy ra sự cố pod CockroachDB. Hệ thống vẫn bảo toàn tính nhất quán của tồn kho ghế và phục hồi về trạng thái 3 nút cơ sở dữ liệu đang hoạt động sau khi Chaos Mesh PodChaos được áp dụng.
