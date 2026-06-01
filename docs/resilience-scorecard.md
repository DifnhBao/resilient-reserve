# Bảng điểm Resilience

## 1. Thông tin dự án

| Trường | Giá trị |
|---|---|
| Dự án | The Resilient Reserve |
| Project ID | 124 |
| Category | 13 - Cloud-Native Databases |
| Database | CockroachDB |
| Platform | Kubernetes |
| Chaos Tool | Chaos Mesh |
| Dataset | Flight_Reservations |
| Sinh viên | Lê Đình Bảo |

---

## 2. Mô hình chấm điểm

| Hạng mục | Trọng số |
|---|---:|
| Availability | 20 |
| Consistency | 25 |
| Recovery | 20 |
| Performance | 15 |
| Self-Healing Automation | 10 |
| Observability | 10 |
| **Total** | **100** |

---

## 3. Experiment cuối cùng: Pod Kill

### 3.1 Thiết lập Experiment

| Hạng mục | Giá trị |
|---|---|
| Fault được inject | Kill một CockroachDB pod |
| Chaos tool | Chaos Mesh PodChaos |
| Benchmark runner | Kubernetes Job |
| API endpoint | `reservation-api.resilient-reserve.svc.cluster.local:3000` |
| Target flight | `VNPODKILLJOB7` |
| Total seats | 3000 |
| Total requests | 1500 |
| Concurrency | 1 |
| Chaos trigger | 5 giây sau khi benchmark bắt đầu |

---

## 4. Kết quả Benchmark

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
| HTTP 201 responses | 1500 |
| Errors | 0 |

Output của benchmark:

```json
{
  "experiment": "pod-kill-final",
  "total_requests": 1500,
  "concurrency": 1,
  "success": 1500,
  "failed": 0,
  "success_rate": 100,
  "avg_latency_ms": 131.25,
  "p95_latency_ms": 364.35,
  "p99_latency_ms": 734.66,
  "throughput_tps": 7.88,
  "status_breakdown": {
    "201": 1500
  },
  "sample_errors": []
}
```

---

## 5. Evidence về Recovery

Trong experiment, Chaos Mesh kill một CockroachDB pod.

Lifecycle quan sát được:

```txt
cockroachdb-0 Terminating
cockroachdb-0 Pending
cockroachdb-0 ContainerCreating
cockroachdb-0 Running
cockroachdb-0 1/1 Running
```

Sau experiment:

```txt
cockroachdb-0 1/1 Running
cockroachdb-1 1/1 Running
cockroachdb-2 1/1 Running
```

CockroachDB node status cho thấy cả 3 nodes đều:

```txt
is_available = true
is_live = true
```

Điều này chứng minh database cluster đã recover về trạng thái healthy.

---

## 6. Recovery Time ước tính

Từ pod lifecycle quan sát được, pod bị kill chuyển từ `Pending` sang `1/1 Running` trong khoảng 20-30 giây.

Điều này được quan sát thủ công bằng:

```bash
kubectl get pods -n resilient-reserve -w
```

Một future improvement là tự động hóa recovery-time measurement bằng timestamped logs.

---

## 7. Kết quả Consistency Checker

Các post-chaos checks:

| Check | Kỳ vọng | Kết quả |
|---|---|---|
| `available_seats < 0` | 0 rows | Đạt |
| `available_seats > total_seats` | 0 rows | Đạt |
| Duplicate confirmed seat | 0 rows | Đạt |
| `total_seats = available_seats + confirmed_reservations` | 0 rows | Đạt |

Không phát hiện consistency violations.

---

## 8. Scorecard

| Hạng mục | Trọng số | Điểm | Giải thích |
|---|---:|---:|---|
| Availability | 20 | 20 | 1500/1500 requests thành công trong pod failure experiment. |
| Consistency | 25 | 25 | Tất cả consistency checks trả về zero violations. |
| Recovery | 20 | 18 | Kubernetes tái tạo pod bị kill và CockroachDB trở lại trạng thái có 3 live nodes. Exact recovery time được quan sát thủ công thay vì đo tự động. |
| Performance | 15 | 14 | Latency vẫn acceptable: avg 131.25 ms, p95 364.35 ms, p99 734.66 ms. |
| Self-Healing Automation | 10 | 10 | StatefulSet tái tạo failed pod mà không cần manual database repair. |
| Observability | 10 | 9 | Benchmark logs, pod status, node status, và consistency outputs đã được lưu. |
| **Total** | **100** | **96** | Excellent resilience dưới Pod Kill failure. |

---

## 9. Diễn giải

Final Pod Kill experiment đã đạt.

Hệ thống duy trì full availability cho workload được kiểm thử. Toàn bộ 1500 reservation requests hoàn tất thành công dù một CockroachDB pod bị kill trong lúc execution.

Hệ thống cũng duy trì consistency. Không có negative seat counts, không có duplicate confirmed seats, và không có mismatch giữa total seats và confirmed reservations.

Kết quả cho thấy Kubernetes StatefulSet, PersistentVolumeClaims, và CockroachDB replication có thể cung cấp cloud-native self-healing behavior mạnh cho workload này.

---

## 10. Evidence Files

Final Pod Kill evidence được lưu trong:

- `results/pod-kill/pod-kill-final-job-result.txt`
- `results/pod-kill/pods-after-pod-kill-final.txt`
- `results/pod-kill/cockroach-node-status-after-pod-kill-final.txt`
- `results/pod-kill/consistency-check-after-pod-kill-final.txt`

---

## 11. Giới hạn

Experiment này tập trung vào single-pod failure. Nó chưa đánh giá đầy đủ:

- Severe network partition.
- Multi-node failure.
- High-concurrency contention dưới chaos.
- Fully automated recovery time measurement.

Những mục này có thể được bổ sung như future extensions.

---

## 12. Kết luận cuối cùng

The Resilient Reserve đạt kết quả Excellent cho Pod Kill failure scenario.

Hệ thống đã thể hiện:

- Recovery tự động.
- Success rate 100% cho workload được kiểm thử.
- Zero consistency violations.
- Persistent data sau pod recreation.
- Ba live CockroachDB nodes sau recovery.
