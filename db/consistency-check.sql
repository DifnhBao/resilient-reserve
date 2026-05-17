USE flight_reservations;

-- 1 available_seats không được âm
SELECT
  'NEGATIVE_AVAILABLE_SEATS' AS check_name,
  flight_id,
  flight_no,
  available_seats
FROM flights
WHERE available_seats < 0;

-- 2 Không được có số ghế trống lớn hơn tổng ghế
SELECT
  'AVAILABLE_GREATER_THAN_TOTAL' AS check_name,
  flight_id,
  flight_no,
  total_seats,
  available_seats
FROM flights
WHERE available_seats > total_seats;

-- 3. Không được trùng ghế trên cùng chuyến bay
SELECT
  'DUPLICATE_SEAT' AS check_name,
  flight_id,
  seat_no,
  COUNT(*) AS duplicate_count
FROM reservations
WHERE status = 'CONFIRMED'
GROUP BY flight_id, seat_no
HAVING COUNT(*) > 1;

-- 4. Tổng ghế phải khớp:
-- total_seats = available_seats + số reservation CONFIRMED
SELECT
  'SEAT_COUNT_MISMATCH' AS check_name,
  f.flight_id,
  f.flight_no,
  f.total_seats,
  f.available_seats,
  COUNT(r.reservation_id) AS confirmed_count,
  f.available_seats + COUNT(r.reservation_id) AS computed_total
FROM flights f
LEFT JOIN reservations r
  ON f.flight_id = r.flight_id
 AND r.status = 'CONFIRMED'
GROUP BY f.flight_id, f.flight_no, f.total_seats, f.available_seats
HAVING f.total_seats <> f.available_seats + COUNT(r.reservation_id);
