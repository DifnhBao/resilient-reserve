# Tài liệu thiết kế 2 trang

## Dự án

**The Resilient Reserve**  
**Project ID:** 124  
**Category:** 13 - Cloud-Native Databases  
**Dataset:** Flight_Reservations  
**Sinh viên:** Lê Đình Bảo  

---

## 1. Mục tiêu thiết kế

Mục tiêu là thiết kế một cloud-native distributed database system có thể chịu được database pod failure trong lúc active flight reservation transactions đang diễn ra.

Hệ thống phải đảm bảo reservation workload không tạo ra:

- Overbooking.
- Available seat count âm.
- Duplicate confirmed seats.
- Mất committed reservations.
- Total seat counts không nhất quán.

Thiết kế tập trung vào tương tác giữa Kubernetes self-healing và distributed database consistency.

---

## 2. Kiến trúc cấp cao

```txt
Benchmark Job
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

Chaos Mesh inject PodChaos vào CockroachDB layer.
```

Các component chính:

| Component | Vai trò thiết kế |
|---|---|
| CockroachDB StatefulSet | Distributed SQL database gồm 3 node |
| PersistentVolumeClaim | Giữ database state qua pod restart |
| Headless Service | Cho phép CockroachDB internal discovery |
| Public DB Service | Cung cấp SQL endpoint ổn định |
| Reservation API | Thực hiện reservation transaction |
| Benchmark Job | Tạo in-cluster workload |
| Chaos Mesh | Inject controlled pod failure |

---

## 3. Thiết kế Database và Transaction

Database bao gồm:

- `airports`
- `customers`
- `flights`
- `reservations`
- `reservation_events`

Các core tables là `flights` và `reservations`.

Các constraint quan trọng:

```sql
CHECK (available_seats >= 0)
CHECK (available_seats <= total_seats)
UNIQUE (flight_id, seat_no)
```

Invariant chính:

```txt
total_seats = available_seats + confirmed_reservations
```

Reservation transaction:

```txt
BEGIN
1. Đọc target flight.
2. Validate available_seats > 0.
3. Insert confirmed reservation.
4. Giảm available_seats.
5. Insert reservation event.
6. COMMIT
```

Nếu CockroachDB trả về Serializable transaction retry error, API sẽ retry transaction. Thiết kế này ngăn concurrent booking anomalies.

---

## 4. Các quyết định thiết kế Kubernetes

CockroachDB sử dụng `StatefulSet` thay vì `Deployment` vì database nodes cần stable identity và storage.

| Lựa chọn thiết kế | Lý do |
|---|---|
| StatefulSet | Stable pod identity: `cockroachdb-0`, `cockroachdb-1`, `cockroachdb-2` |
| PVC per pod | Data vẫn tồn tại sau pod deletion và recreation |
| Headless service | CockroachDB pods có thể discover lẫn nhau |
| ClusterIP service | API có thể kết nối tới DB endpoint ổn định |
| Readiness probe | Ngăn routing tới DB/API pod chưa ready |
| Liveness probe | Cho phép Kubernetes restart unhealthy containers |
| Kubernetes Job | Benchmark chạy bên trong cluster, tránh port-forward noise |

---

## 5. Thiết kế Chaos Experiment

Experiment chính là Pod Kill fault.

Mô hình fault:

```txt
Chaos Mesh kill một CockroachDB pod trong lúc active reservation workload đang chạy.
```

Thiết kế final workload:

| Hạng mục | Giá trị |
|---|---:|
| Target flight | VNPODKILLJOB7 |
| Total seats | 3000 |
| Total requests | 1500 |
| Concurrency | 1 |
| Chaos trigger | 5 giây sau khi benchmark bắt đầu |

Concurrency được đặt là 1 cho Final Pod Kill experiment để cô lập infrastructure failure khỏi transaction-contention errors. High-contention behavior đã được kiểm thử riêng trong các dry runs trước đó.

Hành vi kỳ vọng:

- Một CockroachDB pod bị kill.
- Kubernetes tái tạo pod.
- PVC được reattach.
- CockroachDB join lại cluster.
- API tiếp tục phục vụ thông qua service endpoint.
- Consistency checker trả về zero violations.

---

## 6. Kế hoạch đánh giá

Hệ thống được đánh giá bằng ba nhóm evidence.

### 6.1 Workload Metrics

Thu thập từ benchmark Job:

- Total requests.
- Successful requests.
- Failed requests.
- Success rate.
- Average latency.
- P95 latency.
- P99 latency.
- Throughput.

### 6.2 Recovery Evidence

Thu thập từ Kubernetes và CockroachDB:

- Pod lifecycle trong lúc failure.
- Pod status sau recovery.
- CockroachDB `node status`.
- Số live nodes sau chaos.

### 6.3 Consistency Evidence

Thu thập từ SQL checker:

- Không có `available_seats` âm.
- Không có `available_seats > total_seats`.
- Không có duplicate confirmed seat.
- Không có mismatch giữa total seats và confirmed reservations.

---

## 7. Tóm tắt evidence cuối cùng

Final Pod Kill experiment tạo ra kết quả sau:

| Metric | Giá trị |
|---|---:|
| Total requests | 1500 |
| Successful requests | 1500 |
| Failed requests | 0 |
| Success rate | 100% |
| Average latency | 131.25 ms |
| P95 latency | 364.35 ms |
| P99 latency | 734.66 ms |
| Throughput | 7.88 TPS |

Sau experiment, cả ba CockroachDB nodes đều live:

```txt
cockroachdb-0  is_available=true  is_live=true
cockroachdb-1  is_available=true  is_live=true
cockroachdb-2  is_available=true  is_live=true
```

Consistency checker trả về zero rows cho tất cả checks.

---

## 8. Kết luận thiết kế

Thiết kế này chứng minh rằng Kubernetes StatefulSet, PersistentVolumeClaims, CockroachDB replication, và transaction-level consistency checks có thể phối hợp để cung cấp cloud-native resilience cho một distributed flight reservation workload.
