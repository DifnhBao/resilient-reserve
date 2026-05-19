const express = require("express");
const cors = require("cors");
const { Pool } = require("pg");
const promClient = require("prom-client");

const app = express();
app.use(cors());
app.use(express.json());

const PORT = process.env.PORT || 3000;

const pool = new Pool({
  host: process.env.DB_HOST || "localhost",
  port: Number(process.env.DB_PORT || 26257),
  database: process.env.DB_NAME || "flight_reservations",
  user: process.env.DB_USER || "root",
  password: process.env.DB_PASSWORD || "",
  ssl: false,
  max: Number(process.env.DB_POOL_SIZE || 10),
});

// Mục tiêu: khi DB pod bị kill, API ghi log lỗi thay vì crash process.
pool.on("error", (error) => {
  console.error("Unexpected database pool error:", {
    message: error.message,
    code: error.code,
  });
});

process.on("unhandledRejection", (reason) => {
  console.error("Unhandled promise rejection:", reason);
});

process.on("uncaughtException", (error) => {
  console.error("Uncaught exception:", {
    message: error.message,
    code: error.code,
    stack: error.stack,
  });
});

const register = new promClient.Registry();
promClient.collectDefaultMetrics({ register });

const requestCounter = new promClient.Counter({
  name: "reservation_api_requests_total",
  help: "Total API requests",
  labelNames: ["method", "route", "status"],
});

const reservationLatency = new promClient.Histogram({
  name: "reservation_transaction_latency_ms",
  help: "Reservation transaction latency in milliseconds",
  buckets: [5, 10, 25, 50, 100, 250, 500, 1000, 2000, 5000],
});

const reservationSuccessCounter = new promClient.Counter({
  name: "reservation_success_total",
  help: "Total successful reservations",
});

const reservationFailureCounter = new promClient.Counter({
  name: "reservation_failure_total",
  help: "Total failed reservations",
  labelNames: ["reason"],
});

const transactionRetryCounter = new promClient.Counter({
  name: "reservation_transaction_retries_total",
  help: "Total transaction retries",
});

register.registerMetric(requestCounter);
register.registerMetric(reservationLatency);
register.registerMetric(reservationSuccessCounter);
register.registerMetric(reservationFailureCounter);
register.registerMetric(transactionRetryCounter);

function isRetryableCockroachError(error) {
  const message = String(error.message || "").toLowerCase();
  return (
    error.code === "40001" ||
    message.includes("restart transaction") ||
    message.includes("retry transaction") ||
    message.includes("serialization")
  );
}

// async function runSerializableTransaction(fn, maxRetries = 5) {
//   let lastError;

//   for (let attempt = 1; attempt <= maxRetries; attempt++) {
//     const client = await pool.connect();

//     try {
//       await client.query("BEGIN");

//       const result = await fn(client, attempt);

//       await client.query("COMMIT");
//       return result;
//     } catch (error) {
//       lastError = error;

//       try {
//         await client.query("ROLLBACK");
//       } catch (_) {}

//       if (isRetryableCockroachError(error) && attempt < maxRetries) {
//         transactionRetryCounter.inc();
//         await new Promise((resolve) => setTimeout(resolve, attempt * 50));
//         continue;
//       }

//       throw error;
//     } finally {
//       client.release();
//     }
//   }

//   throw lastError;
// }

/*
  BEGIN chỉ mở một lần.
  SAVEPOINT cockroach_restart tạo điểm retry đúng kiểu CockroachDB.
  Khi lỗi 40001, rollback về savepoint, không phải bỏ toàn bộ connection flow.
  maxRetries tăng từ 5 lên 10.
  backoff tăng dần để giảm xung đột.
*/
async function runSerializableTransaction(fn, maxRetries = 10) {
  const client = await pool.connect();

  try {
    await client.query("BEGIN");
    await client.query("SAVEPOINT cockroach_restart");

    for (let attempt = 1; attempt <= maxRetries; attempt++) {
      try {
        const result = await fn(client, attempt);

        await client.query("RELEASE SAVEPOINT cockroach_restart");
        await client.query("COMMIT");

        return result;
      } catch (error) {
        if (isRetryableCockroachError(error) && attempt < maxRetries) {
          transactionRetryCounter.inc();

          await client.query("ROLLBACK TO SAVEPOINT cockroach_restart");

          const backoffMs = Math.min(1000, attempt * attempt * 50);
          await new Promise((resolve) => setTimeout(resolve, backoffMs));

          continue;
        }

        throw error;
      }
    }
  } catch (error) {
    try {
      await client.query("ROLLBACK");
    } catch (_) {}

    throw error;
  } finally {
    client.release();
  }
}

app.get("/live", (req, res) => {
  requestCounter.inc({ method: "GET", route: "/live", status: "200" });
  res.status(200).json({
    status: "alive",
    uptime_seconds: process.uptime(),
  });
});

app.get("/health", async (req, res) => {
  try {
    await pool.query("SELECT 1");
    requestCounter.inc({ method: "GET", route: "/health", status: "200" });
    res.status(200).json({ status: "ok", db: "connected" });
  } catch (error) {
    requestCounter.inc({ method: "GET", route: "/health", status: "500" });
    res.status(500).json({ status: "error", message: error.message });
  }
});

app.get("/flights", async (req, res) => {
  try {
    const result = await pool.query(`
      SELECT
        flight_id,
        flight_no,
        origin_airport,
        destination_airport,
        departure_time,
        arrival_time,
        total_seats,
        available_seats,
        price
      FROM flights
      ORDER BY flight_no
    `);

    requestCounter.inc({ method: "GET", route: "/flights", status: "200" });
    res.json(result.rows);
  } catch (error) {
    requestCounter.inc({ method: "GET", route: "/flights", status: "500" });
    res.status(500).json({ message: error.message });
  }
});

app.post("/reservations", async (req, res) => {
  const start = process.hrtime.bigint();
  const { customer_id, flight_id, seat_no } = req.body;

  if (!customer_id || !flight_id || !seat_no) {
    reservationFailureCounter.inc({ reason: "bad_request" });
    requestCounter.inc({ method: "POST", route: "/reservations", status: "400" });
    return res.status(400).json({
      message: "customer_id, flight_id, and seat_no are required",
    });
  }

  try {
    const result = await runSerializableTransaction(async (client, attempt) => {
      const flightResult = await client.query(
        `
        SELECT flight_id, flight_no, available_seats
        FROM flights
        WHERE flight_id = $1
        `,
        [flight_id]
      );

      if (flightResult.rows.length === 0) {
        const err = new Error("Flight not found");
        err.statusCode = 404;
        throw err;
      }

      const flight = flightResult.rows[0];

      if (Number(flight.available_seats) <= 0) {
        const err = new Error("Sold out");
        err.statusCode = 409;
        throw err;
      }

      const insertResult = await client.query(
        `
        INSERT INTO reservations (
          customer_id,
          flight_id,
          seat_no,
          status,
          payment_status
        )
        VALUES ($1, $2, $3, 'CONFIRMED', 'PAID')
        RETURNING reservation_id, customer_id, flight_id, seat_no, status, booking_time
        `,
        [customer_id, flight_id, seat_no]
      );

      await client.query(
        `
        UPDATE flights
        SET available_seats = available_seats - 1
        WHERE flight_id = $1
        `,
        [flight_id]
      );

      await client.query(
        `
        INSERT INTO reservation_events (
          reservation_id,
          event_type,
          node_info
        )
        VALUES ($1, 'RESERVATION_CONFIRMED', $2)
        `,
        [
          insertResult.rows[0].reservation_id,
          process.env.HOSTNAME || "local-api",
        ]
      );

      return {
        reservation: insertResult.rows[0],
        attempt,
      };
    });

    const end = process.hrtime.bigint();
    const latencyMs = Number(end - start) / 1_000_000;

    reservationLatency.observe(latencyMs);
    reservationSuccessCounter.inc();
    requestCounter.inc({ method: "POST", route: "/reservations", status: "201" });

    res.status(201).json({
      success: true,
      latency_ms: latencyMs,
      transaction_attempt: result.attempt,
      reservation: result.reservation,
    });
  } catch (error) {
    const status = error.statusCode || (error.code === "23505" ? 409 : 500);
    const reason =
      error.code === "23505"
        ? "duplicate_seat"
        : error.message === "Sold out"
        ? "sold_out"
        : error.message === "Flight not found"
        ? "flight_not_found"
        : "internal_error";

    reservationFailureCounter.inc({ reason });
    requestCounter.inc({
      method: "POST",
      route: "/reservations",
      status: String(status),
    });

    res.status(status).json({
      success: false,
      message: error.message,
      code: error.code,
    });
  }
});

app.get("/metrics", async (req, res) => {
  res.set("Content-Type", register.contentType);
  res.end(await register.metrics());
});

process.on("SIGTERM", async () => {
  console.log("SIGTERM received, closing database pool...");
  await pool.end();
  process.exit(0);
});

app.listen(PORT, () => {
  console.log(`Reservation API listening on port ${PORT}`);
});