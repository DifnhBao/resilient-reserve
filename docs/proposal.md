# Đề xuất dự án

## 1. Thông tin dự án

**Tên nhóm:** Resilient Reserve  
**Thành viên nhóm:** Lê Đình Bảo  
**Project ID:** 124  
**Category:** 13 - Cloud-Native Databases  
**Topic:** Chaos Engineering for DBs: The Resilient Reserve  
**Dataset:** Flight_Reservations  

**Tiêu đề dự án:**  
The Resilient Reserve: Chaos Engineering for a Distributed Flight Reservation Database

---

## 2. Mục tiêu và phát biểu vấn đề

### Lý do

Flight reservation systems rất nhạy cảm với consistency errors. Một sự cố overbooking duy nhất có thể confirm cùng một seat cho hai passenger hoặc làm cho số lượng available seats trở nên không hợp lệ. Trong môi trường distributed database, các rủi ro này nghiêm trọng hơn khi một database node bị lỗi trong lúc active transactions đang diễn ra.

Dự án này kiểm thử một cloud-native distributed database trong một failure scenario thực tế: một database pod bị kill trong khi reservation requests đang được xử lý.

Câu hỏi nghiên cứu chính là:

> Một distributed database được deploy trên Kubernetes có thể tự động recover sau database pod failure trong khi vẫn duy trì flight reservation consistency hay không?

### Core Logic

Dự án dựa trên bốn cơ chế chính:

1. **Replication and quorum:** CockroachDB replicate data trên một cluster gồm 3 node. Với 3 node, cluster có thể chịu được một node bị lỗi miễn là các node còn lại vẫn duy trì được majority.
2. **Serializable transactions:** Việc tạo reservation và giảm seat count được thực thi như một SQL transaction duy nhất để ngăn overbooking.
3. **Kubernetes self-healing:** StatefulSet tái tạo database pod bị lỗi và reattach persistent volume của nó.
4. **Chaos engineering:** Chaos Mesh inject PodChaos để validate failure-handling behavior thay vì chỉ giả định rằng hệ thống hoạt động đúng.

---

## 3. Đặc tả Dataset

### Nguồn

Dataset: `Flight_Reservations`

Trong dự án này, dataset được biểu diễn dưới dạng relational schema được thiết kế cho airline reservation domain.

### Schema

Các table chính:

| Table | Mục đích |
|---|---|
| `airports` | Lưu airport codes và locations |
| `customers` | Lưu customer information |
| `flights` | Lưu flight schedule và seat inventory |
| `reservations` | Lưu confirmed reservations |
| `reservation_events` | Lưu event logs cho reservation operations |

Các attribute quan trọng:

| Attribute | Mô tả |
|---|---|
| `flight_id` | Unique flight identifier |
| `flight_no` | Human-readable flight number |
| `customer_id` | Unique customer identifier |
| `reservation_id` | Unique reservation identifier |
| `seat_no` | Seat number được customer chọn |
| `total_seats` | Tổng số seats trên một flight |
| `available_seats` | Số seats còn available |
| `status` | Reservation status |
| `booking_time` | Reservation timestamp |

Các constraint quan trọng:

```sql
CHECK (available_seats >= 0)
CHECK (available_seats <= total_seats)
UNIQUE (flight_id, seat_no)
```

### Fragmentation / Distribution Strategy

Application không tự fragment các table. Thay vào đó, physical data distribution được ủy quyền cho CockroachDB.

CockroachDB phân phối và replicate data ranges nội bộ trên ba database nodes. API truy cập database thông qua một SQL endpoint, thể hiện distribution transparency từ góc nhìn application.

---

## 4. Kiến trúc hệ thống

### Nodes / Sites

Hệ thống mô phỏng ba distributed database sites:

- `cockroachdb-0`
- `cockroachdb-1`
- `cockroachdb-2`

Các cloud-native components bổ sung:

- 2 Reservation API replicas.
- 1 Kubernetes benchmark Job.
- Chaos Mesh controller và daemon.

### Communication Layer

Reservation API giao tiếp với CockroachDB thông qua PostgreSQL wire protocol.

API sử dụng Kubernetes Service endpoint thay vì hard-coded pod IPs:

```txt
cockroachdb-public.resilient-reserve.svc.cluster.local
```

Benchmark runner cũng kết nối tới API thông qua internal Kubernetes Service:

```txt
reservation-api.resilient-reserve.svc.cluster.local:3000
```

### Storage

Mỗi CockroachDB pod sử dụng một Kubernetes PersistentVolumeClaim:

```txt
datadir-cockroachdb-0
datadir-cockroachdb-1
datadir-cockroachdb-2
```

Điều này đảm bảo data được giữ lại sau khi pod restart.

### Architecture Diagram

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

Chaos Mesh PodChaos kill một CockroachDB pod trong lúc workload đang chạy.
```

---

## 5. Tech Stack và kế hoạch triển khai

| Hạng mục | Công nghệ |
|---|---|
| Programming language | Node.js |
| API framework | Express |
| Database | CockroachDB v24.1.0 |
| Containerization | Docker |
| Orchestration | Kubernetes / kind |
| Storage | PersistentVolumeClaim |
| Failure injection | Chaos Mesh |
| Benchmarking | Custom Node.js benchmark script |
| Validation | SQL consistency checker |

Kế hoạch triển khai:

1. Deploy CockroachDB dưới dạng Kubernetes StatefulSet gồm 3 node.
2. Tạo schema `Flight_Reservations` và seed data.
3. Implement Reservation API endpoints.
4. Implement transaction logic cho việc tạo reservation.
5. Build Docker images cho API và benchmark runner.
6. Chạy benchmark bên trong Kubernetes bằng Job.
7. Inject pod failure bằng Chaos Mesh PodChaos.
8. Validate recovery bằng Kubernetes pod status và CockroachDB node status.
9. Validate correctness bằng SQL consistency checks.
10. Tạo Resilience Scorecard cuối cùng và proof video.

---

## 6. Success Metrics và phân tích

Các quantitative metrics:

| Metric | Mục đích |
|---|---|
| Total requests | Workload size |
| Successful requests | Đo availability |
| Failed requests | Đo user-visible failure |
| Success rate | Availability metric chính |
| Average latency | Response-time behavior tổng quát |
| P95 latency | Tail latency |
| P99 latency | Extreme tail latency |
| Throughput | Transactions per second |
| DB live nodes | Trạng thái cluster recovery |
| Consistency violation count | Correctness sau chaos |

Failure scenario:

```txt
Kill một CockroachDB pod trong khi reservation benchmark đang chạy.
```

Kết quả correctness kỳ vọng:

- Không có `available_seats` âm.
- Không có `available_seats > total_seats`.
- Không có duplicate confirmed seat.
- Không có mismatch giữa `total_seats`, `available_seats`, và confirmed reservations.

---

## 7. Kết quả kỳ vọng

Kết quả kỳ vọng là một working cloud-native distributed database prototype có thể chịu được một database pod failure mà không mất committed reservations hoặc làm hỏng seat counts.

Các sản phẩm bàn giao cuối cùng sẽ bao gồm:

- Kubernetes manifests.
- Dockerized Reservation API.
- Dockerized benchmark runner.
- CockroachDB schema và seed data.
- Chaos Mesh PodChaos manifest.
- SQL consistency checker.
- Resilience Scorecard.
- Analysis report.
- Proof video dài 3-5 phút.

---

## 8. Các mốc dự án

| Milestone | Mô tả | Trạng thái |
|---|---|---|
| 1 | Environment setup với Docker, Kubernetes, và kind | Hoàn thành |
| 2 | CockroachDB 3-node StatefulSet deployment | Hoàn thành |
| 3 | Flight_Reservations schema và seed data | Hoàn thành |
| 4 | Reservation API implementation | Hoàn thành |
| 5 | Benchmark runner implementation | Hoàn thành |
| 6 | Chaos Mesh installation | Hoàn thành |
| 7 | Final Pod Kill experiment | Hoàn thành |
| 8 | Resilience Scorecard và analysis report | Hoàn thành |
| 9 | Demo video | Sẽ được ghi hình |
