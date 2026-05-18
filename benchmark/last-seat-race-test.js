const axios = require("axios");
const fs = require("fs");
const path = require("path");

const API_BASE_URL = process.env.API_BASE_URL || "http://localhost:3000";
const EXPERIMENT = process.env.EXPERIMENT || "baseline";
const RACE_REQUESTS = Number(process.env.RACE_REQUESTS || 10);

async function main() {
  const flightsRes = await axios.get(`${API_BASE_URL}/flights`);

  /*
  Vì VN999 chỉ có 1 ghế, kết quả kỳ vọng rất rõ:
    10 request đồng thời tranh cùng ghế LAST-SEAT
    1 request thành công
    9 request thất bại do duplicate_seat hoặc conflict
    consistency checker vẫn 0 rows
  */
  const flight = flightsRes.data.find((f) => f.flight_no === "VN999");

  if (!flight) {
    throw new Error("VN999 not found");
  }

  const customerIds = [
    "65ad8681-ba3a-4b5e-a2fc-9d9f152ef394",
    "157cba67-73e2-4d36-97b2-4ce2dc166efd",
    "bef5e043-c2f9-42df-8f49-f2b7c92acfad",
  ];

  const start = Date.now();

  const tasks = Array.from({ length: RACE_REQUESTS }, (_, i) => {
    return axios
      .post(`${API_BASE_URL}/reservations`, {
        customer_id: customerIds[i % customerIds.length],
        flight_id: flight.flight_id,
        seat_no: "LAST-SEAT",
      })
      .then((res) => ({
        ok: true,
        status: res.status,
        data: res.data,
      }))
      .catch((error) => ({
        ok: false,
        status: error.response?.status || 0,
        message: error.response?.data?.message || error.message,
        code: error.response?.data?.code,
      }));
  });

  const results = await Promise.all(tasks);
  const durationSec = (Date.now() - start) / 1000;

  const success = results.filter((r) => r.ok).length;
  const failed = results.length - success;

  const metrics = {
    experiment: EXPERIMENT,
    scenario: "concurrent booking same seat",
    flight_no: flight.flight_no,
    seat_no: "LAST-SEAT",
    total_requests: results.length,
    success,
    failed,
    duration_sec: Number(durationSec.toFixed(2)),
    status_breakdown: results.reduce((acc, r) => {
      acc[r.status] = (acc[r.status] || 0) + 1;
      return acc;
    }, {}),
    results,
    expected_behavior:
      "Only one request should succeed for the same flight_id and seat_no. Others should fail with duplicate seat or conflict.",
    consistency_expectation:
      "No duplicate confirmed reservation for the same flight_id and seat_no.",
  };

  console.log(JSON.stringify(metrics, null, 2));

  const outputDir = path.join(__dirname, "..", "results", EXPERIMENT);
  fs.mkdirSync(outputDir, { recursive: true });
  fs.writeFileSync(
    path.join(outputDir, "last-seat-race-test-metrics.json"),
    JSON.stringify(metrics, null, 2)
  );
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});