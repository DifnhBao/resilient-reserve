const axios = require("axios");
const fs = require("fs");
const path = require("path");

const API_BASE_URL = process.env.API_BASE_URL || "http://localhost:3000";
const TOTAL_REQUESTS = Number(process.env.TOTAL_REQUESTS || 20);
const CONCURRENCY = Number(process.env.CONCURRENCY || 5);
const EXPERIMENT = process.env.EXPERIMENT || "baseline";
const FLIGHT_NO = process.env.FLIGHT_NO || "VNPODKILLJOB1";
const HTTP_TIMEOUT_MS = Number(process.env.HTTP_TIMEOUT_MS || 10000);

function percentile(values, p) {
  if (values.length === 0) return 0;
  const sorted = [...values].sort((a, b) => a - b);
  const index = Math.ceil((p / 100) * sorted.length) - 1;
  return sorted[Math.max(0, Math.min(index, sorted.length - 1))];
}

async function getSeedData() {
  const flightsRes = await axios.get(`${API_BASE_URL}/flights`, {
    timeout: HTTP_TIMEOUT_MS,
  });

  const flights = flightsRes.data;

  if (!flights.length) {
    throw new Error("No flights found");
  }

  return { flights };
}

async function reserveOnce(customerId, flightId, seatNo) {
  const start = process.hrtime.bigint();

  try {
    const response = await axios.post(`${API_BASE_URL}/reservations`, {
      customer_id: customerId,
      flight_id: flightId,
      seat_no: seatNo,
    }, {
      timeout: HTTP_TIMEOUT_MS,
    });

    const end = process.hrtime.bigint();

    return {
      ok: true,
      status: response.status,
      latency_ms: Number(end - start) / 1_000_000,
      data: response.data,
    };
  } catch (error) {
    const end = process.hrtime.bigint();

    return {
      ok: false,
      status: error.response?.status || 0,
      latency_ms: Number(end - start) / 1_000_000,
      message: error.response?.data?.message || error.message,
      code: error.response?.data?.code || error.code,
    };
  }
}

async function runPool(tasks, concurrency) {
  const results = [];
  let index = 0;

  async function worker() {
    while (index < tasks.length) {
      const current = index++;
      results[current] = await tasks[current]();
    }
  }

  const workers = Array.from(
    { length: Math.min(concurrency, tasks.length) },
    () => worker()
  );

  await Promise.all(workers);
  return results;
}

async function main() {
  const startWall = Date.now();

  const customerIds = [
    "65ad8681-ba3a-4b5e-a2fc-9d9f152ef394",
    "157cba67-73e2-4d36-97b2-4ce2dc166efd",
    "bef5e043-c2f9-42df-8f49-f2b7c92acfad",
  ];

  const { flights } = await getSeedData();

  if (!FLIGHT_NO) {
    throw new Error("Missing required env FLIGHT_NO");
  }

  const flight = flights.find((f) => f.flight_no === FLIGHT_NO);

  if (!flight) {
    throw new Error(`Target flight not found: ${FLIGHT_NO}`);
  }

  if (Number(flight.available_seats) <= 0) {
    throw new Error(
      `Target flight ${FLIGHT_NO} is sold out. available_seats=${flight.available_seats}`
    );
  }

  console.log("Selected flight:", {
    flight_no: flight.flight_no,
    flight_id: flight.flight_id,
    total_seats: flight.total_seats,
    available_seats: flight.available_seats,
  });

  const runId = `${Date.now()}-${Math.floor(Math.random() * 100000)}`;

  const tasks = Array.from({ length: TOTAL_REQUESTS }, (_, i) => {
    const customerId = customerIds[i % customerIds.length];
    const seatNo = `B-${runId}-${i + 1}`;
    return () => reserveOnce(customerId, flight.flight_id, seatNo);
  });

  const results = await runPool(tasks, CONCURRENCY);
  const durationSec = (Date.now() - startWall) / 1000;

  const success = results.filter((r) => r.ok).length;
  const failed = results.length - success;
  const latencies = results.map((r) => r.latency_ms);

  const metrics = {
    experiment: EXPERIMENT,
    api_base_url: API_BASE_URL,
    total_requests: results.length,
    concurrency: CONCURRENCY,
    success,
    failed,
    success_rate: Number(((success / results.length) * 100).toFixed(2)),
    avg_latency_ms: Number(
      (latencies.reduce((sum, v) => sum + v, 0) / latencies.length).toFixed(2)
    ),
    p95_latency_ms: Number(percentile(latencies, 95).toFixed(2)),
    p99_latency_ms: Number(percentile(latencies, 99).toFixed(2)),
    throughput_tps: Number((results.length / durationSec).toFixed(2)),
    duration_sec: Number(durationSec.toFixed(2)),
    status_breakdown: results.reduce((acc, r) => {
      acc[r.status] = (acc[r.status] || 0) + 1;
      return acc;
    }, {}),
    sample_errors: results.filter((r) => !r.ok).slice(0, 5),
  };

  console.log(JSON.stringify(metrics, null, 2));

  const outputDir = path.join(__dirname, "..", "results", EXPERIMENT);
  fs.mkdirSync(outputDir, { recursive: true });
  fs.writeFileSync(
    path.join(outputDir, "reserve-load-test-metrics.json"),
    JSON.stringify(metrics, null, 2)
  );
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});