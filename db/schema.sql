CREATE DATABASE IF NOT EXISTS flight_reservations;

USE flight_reservations;

CREATE TABLE IF NOT EXISTS airports (
  airport_code STRING PRIMARY KEY,
  city STRING NOT NULL,
  country STRING NOT NULL
);

CREATE TABLE IF NOT EXISTS customers (
  customer_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  full_name STRING NOT NULL,
  email STRING NOT NULL UNIQUE,
  phone STRING
);

CREATE TABLE IF NOT EXISTS flights (
  flight_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  flight_no STRING NOT NULL UNIQUE,
  origin_airport STRING NOT NULL REFERENCES airports(airport_code),
  destination_airport STRING NOT NULL REFERENCES airports(airport_code),
  departure_time TIMESTAMP NOT NULL,
  arrival_time TIMESTAMP NOT NULL,
  total_seats INT NOT NULL CHECK (total_seats >= 0),
  available_seats INT NOT NULL CHECK (available_seats >= 0),
  price DECIMAL(10,2) NOT NULL,
  CONSTRAINT seats_valid CHECK (available_seats <= total_seats)
);

CREATE TABLE IF NOT EXISTS reservations (
  reservation_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_id UUID NOT NULL REFERENCES customers(customer_id),
  flight_id UUID NOT NULL REFERENCES flights(flight_id),
  seat_no STRING NOT NULL,
  status STRING NOT NULL DEFAULT 'CONFIRMED',
  booking_time TIMESTAMP NOT NULL DEFAULT now(),
  payment_status STRING NOT NULL DEFAULT 'PAID',
  UNIQUE (flight_id, seat_no)
);

CREATE TABLE IF NOT EXISTS reservation_events (
  event_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  reservation_id UUID,
  event_type STRING NOT NULL,
  event_time TIMESTAMP NOT NULL DEFAULT now(),
  node_info STRING
);