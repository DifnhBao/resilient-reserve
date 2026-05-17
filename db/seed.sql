USE flight_reservations;

UPSERT INTO airports (airport_code, city, country) VALUES
  ('SGN', 'Ho Chi Minh City', 'Vietnam'),
  ('HAN', 'Ha Noi', 'Vietnam'),
  ('DAD', 'Da Nang', 'Vietnam');

INSERT INTO customers (full_name, email, phone) VALUES
  ('Le Dinh Bao', 'bao@example.com', '0900000001'),
  ('Nguyen Van A', 'a@example.com', '0900000002'),
  ('Tran Thi B', 'b@example.com', '0900000003')
ON CONFLICT (email) DO NOTHING;

INSERT INTO flights (
  flight_no,
  origin_airport,
  destination_airport,
  departure_time,
  arrival_time,
  total_seats,
  available_seats,
  price
) VALUES
  (
    'VN100',
    'SGN',
    'HAN',
    now() + INTERVAL '1 day',
    now() + INTERVAL '1 day 2 hours',
    3,
    3,
    1500000.00
  ),
  (
    'VN200',
    'HAN',
    'DAD',
    now() + INTERVAL '2 days',
    now() + INTERVAL '2 days 1 hour 30 minutes',
    2,
    2,
    1200000.00
  )
ON CONFLICT (flight_no) DO NOTHING;