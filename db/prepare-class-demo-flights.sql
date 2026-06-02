USE flight_reservations;

-- ============================================================
-- Prepare clean demo flights for classroom presentation
-- Project: The Resilient Reserve
--
-- Purpose:
-- - Create clean flights dedicated to the final classroom demo.
-- - Do not delete existing data.
-- - Safe to run multiple times because flight_no is UNIQUE
--   and ON CONFLICT DO NOTHING is used.
-- ============================================================

INSERT INTO flights (
  flight_no,
  origin_airport,
  destination_airport,
  departure_time,
  arrival_time,
  total_seats,
  available_seats,
  price
)
VALUES
  (
    'VNDEMO-POD1',
    'SGN',
    'HAN',
    now() + interval '1 day',
    now() + interval '1 day 2 hours',
    1000,
    1000,
    1500000.00
  ),
  (
    'VNDEMO-BACKUP1',
    'SGN',
    'DAD',
    now() + interval '1 day',
    now() + interval '1 day 1 hour',
    1000,
    1000,
    900000.00
  ),
  (
    'VNDEMO-BASE1',
    'HAN',
    'SGN',
    now() + interval '1 day',
    now() + interval '1 day 2 hours',
    300,
    300,
    1200000.00
  )
ON CONFLICT (flight_no) DO NOTHING;

-- Show demo flight state.
SELECT
  f.flight_no,
  f.total_seats,
  f.available_seats,
  COUNT(r.reservation_id) AS confirmed_reservations
FROM flights f
LEFT JOIN reservations r
  ON f.flight_id = r.flight_id
 AND r.status = 'CONFIRMED'
WHERE f.flight_no IN (
  'VNDEMO-POD1',
  'VNDEMO-BACKUP1',
  'VNDEMO-BASE1'
)
GROUP BY f.flight_no, f.total_seats, f.available_seats
ORDER BY f.flight_no;