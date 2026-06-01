# Báo cáo phân tích

## 1. Giới thiệu

The Resilient Reserve đánh giá resilience của một cloud-native distributed database system. Dự án sử dụng flight reservation workload để kiểm thử liệu một distributed SQL database có thể duy trì availability và consistency khi một database pod bị lỗi hay không.

Final experiment kill một CockroachDB pod trong khi một benchmark Job đang actively gửi reservation requests thông qua Reservation API.

Báo cáo này giải thích các design choices bằng những distributed database concepts từ Özsu và Valduriez, bao gồm transparency, replication, distributed transaction management, failure handling, và communication cost.

---

## 2. Ánh xạ tới các concept của Özsu và Valduriez

| Concept | Cách áp dụng trong dự án này |
|---|---|
| Distribution transparency | API kết nối tới Kubernetes Service thay vì từng DB pod riêng lẻ. |
| Location transparency | Client không cần biết CockroachDB pod nào lưu một reservation. |
| Replication transparency | CockroachDB quản lý internal data replication; API nhìn thấy một SQL database duy nhất. |
| Failure transparency | Database pod bị kill được tái tạo và join lại cluster mà không cần application-level data repair. |
| Distributed transaction management | Việc tạo reservation và giảm seat count được thực thi như một SQL transaction duy nhất. |
| Replica control / quorum | Cluster gồm 3 node có thể chịu được một node failure trong khi vẫn duy trì consistency. |
| Communication cost | Replication và consensus làm tăng latency so với single-node database. |

---

## 3. Thiết kế Distributed Database

Database layer là CockroachDB cluster gồm 3 node:

```txt
cockroachdb-0
cockroachdb-1
cockroachdb-2
```

Mỗi node chạy dưới dạng Kubernetes pod được quản lý bởi StatefulSet. Mỗi node có PersistentVolumeClaim riêng.

API không kết nối tới từng pod IP address riêng lẻ. Thay vào đó, API kết nối thông qua:

```txt
cockroachdb-public.resilient-reserve.svc.cluster.local
```

Điều này hỗ trợ location transparency vì application không cần biết physical location của data.

---

## 4. Replication and Quorum

CockroachDB replicate data ranges trên nhiều node. Trong cluster gồm 3 node, majority quorum là 2 node.

```txt
Total nodes = 3
Majority quorum = 2
Failure tolerated = 1 node
```

Khi một node bị kill, cluster vẫn có thể tiếp tục tiến hành xử lý nếu các node còn lại duy trì majority. Điều này giải thích vì sao hệ thống tiếp tục xử lý reservations trong Pod Kill experiment.

Final experiment kill một CockroachDB pod, nhưng hệ thống vẫn hoàn tất thành công toàn bộ 1500 reservation requests.

---

## 5. Transaction Correctness

Core business operation là flight reservation.

Một reservation transaction đúng phải:

1. Tạo một confirmed reservation.
2. Giảm `available_seats` đi 1.
3. Duy trì invariant:

```txt
total_seats = available_seats + confirmed_reservations
```

Nếu chỉ reservation insert thành công nhưng seat count update thất bại, database sẽ trở nên không nhất quán. Nếu seat count update thành công nhưng reservation insert thất bại, database cũng trở nên không nhất quán.

Vì vậy, cả hai operation phải được thực thi atomically trong một SQL transaction.

Schema cũng enforce:

```sql
UNIQUE (flight_id, seat_no)
```

Điều này ngăn hai confirmed reservations sử dụng cùng một seat trên cùng một flight.

---

## 6. ACID Properties

| ACID Property | Ý nghĩa trong dự án này |
|---|---|
| Atomicity | Insert reservation và decrement seat count phải commit hoặc rollback cùng nhau. |
| Consistency | Seat count và reservation records phải thỏa mãn tất cả invariants. |
| Isolation | Concurrent reservations không được tạo ra overbooking. |
| Durability | Một committed reservation phải tồn tại sau pod failure và restart. |

Final consistency checker xác nhận rằng các properties này vẫn được duy trì sau Pod Kill experiment.

---

## 7. Kubernetes Self-Healing

CockroachDB được deploy dưới dạng StatefulSet vì database nodes cần stable identity và persistent storage.

Cloud-native recovery behavior:

1. Chaos Mesh kill một CockroachDB pod.
2. Kubernetes phát hiện pod đã terminated.
3. StatefulSet tái tạo pod với cùng identity.
4. PVC reattach existing data volume.
5. CockroachDB restart và join lại cluster.
6. Cluster trở lại trạng thái có 3 live nodes.

Lifecycle quan sát được:

```txt
Terminating -> Pending -> ContainerCreating -> Running -> 1/1 Running
```

Điều này thể hiện self-healing ở orchestration layer.

---

## 8. Failure Transparency

Từ góc nhìn client, database được truy cập thông qua một service endpoint. Client không cần biết một database pod cụ thể đã bị kill.

Đây là một ví dụ về failure transparency. Failure được xử lý bởi Kubernetes và CockroachDB thay vì manual application-level recovery.

Benchmark giao tiếp với API, và API giao tiếp với CockroachDB thông qua stable service names. Cách này che giấu physical DB pod identity khỏi workload.

---

## 9. Final Pod Kill Experiment

### 9.1 Cấu hình Experiment

| Hạng mục | Giá trị |
|---|---|
| Fault | Kill một CockroachDB pod |
| Tool | Chaos Mesh PodChaos |
| Benchmark runner | Kubernetes Job |
| Target flight | VNPODKILLJOB7 |
| Total seats | 3000 |
| Total requests | 1500 |
| Concurrency | 1 |
| Chaos trigger | 5 giây sau khi benchmark bắt đầu |

### 9.2 Kết quả Benchmark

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

Kết quả cho thấy workload được kiểm thử vẫn duy trì full availability trong lúc pod failure.

---

## 10. Phân tích Consistency

Sau experiment, consistency checker verify bốn invariants:

1. `available_seats` không âm.
2. `available_seats` không vượt quá `total_seats`.
3. Không tồn tại duplicate confirmed seat.
4. `total_seats = available_seats + confirmed_reservations`.

Tất cả checks đều trả về zero rows.

Điều này có nghĩa là:

- Không xảy ra overbooking.
- Không xảy ra seat count corruption.
- Không xảy ra duplicate seat reservation.
- Core reservation invariant được duy trì.

---

## 11. CAP and Fail-Safe Behavior

Final Pod Kill experiment không làm mất majority quorum. Vì cluster vẫn có đủ live replicas, hệ thống duy trì cả availability cho workload được kiểm thử và consistency.

Trong một network partition nghiêm trọng hơn, khi một partition mất quorum, expected behavior của distributed SQL database là ưu tiên consistency hơn availability. Reject unsafe writes tốt hơn việc accept writes có thể gây split-brain hoặc overbooking.

Đối với flight reservations, đây là trade-off đúng. Tạm thời reject một reservation an toàn hơn việc confirm cùng một seat cho hai passenger.

---

## 12. Communication Cost

Distributed databases cần inter-node communication cho replication và consensus. Communication này làm tăng latency so với single-node database.

Latency đo được trong final experiment:

```txt
Average latency: 131.25 ms
P95 latency: 364.35 ms
P99 latency: 734.66 ms
```

Các metrics này phản ánh cost của việc xử lý transactions trong một replicated distributed database trong khi đang handling pod failure.

---

## 13. Bài học phương pháp luận

Các bài học quan trọng từ experiment:

1. Local `kubectl port-forward` không đáng tin cậy cho chaos benchmarking vì connection có thể bị ngắt khi pods restart.
2. Chạy benchmark dưới dạng Kubernetes Job tạo ra in-cluster measurements sạch hơn.
3. StatefulSet và PVC là thiết yếu cho database pod recovery.
4. Consistency phải được verify bằng SQL queries, không chỉ bằng cách kiểm tra pod status.
5. CockroachDB clock-offset sensitivity có thể xuất hiện trong local Docker/WSL2 environments.
6. Benchmark phải sử dụng một flight có đủ available seats để tránh false `Sold out` failures.
7. Concurrency nên được chọn dựa trên experiment objective: infrastructure failure isolation hoặc transaction-contention stress.

---

## 14. Giới hạn

Final result tập trung vào single-pod failure.

Các giới hạn:

- Network partition đã được chuẩn bị nhưng không được dùng làm final scoring experiment.
- Network latency có thể được bổ sung như future experiment.
- Recovery time được quan sát thủ công bằng `kubectl get pods -w`.
- Final benchmark sử dụng concurrency 1 để cô lập infrastructure failure khỏi transaction contention.

---

## 15. Kết luận

The Resilient Reserve đã chứng minh thành công cloud-native database resilience.

Dưới một CockroachDB pod failure được inject bởi Chaos Mesh:

- Kubernetes tái tạo database pod bị lỗi.
- CockroachDB trở lại trạng thái có 3 live nodes.
- Benchmark hoàn tất thành công 1500/1500 requests.
- Success rate là 100%.
- Consistency checker phát hiện zero violations.

Dự án đáp ứng mục tiêu chính là đánh giá self-healing, availability, và consistency của một distributed database dưới cloud-native failure.
