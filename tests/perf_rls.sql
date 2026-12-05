-- psql -h 127.0.0.1 -p 6000 -d transport -U postgres -f tests/perf_rls.sql

\set ON_ERROR_STOP on
\pset pager off

-- ЗАПОЛНЕНИЕ

-- очистка прошлого запуска
DELETE FROM app.tickets
 WHERE trip_id IN (SELECT id FROM app.trips
                    WHERE departure_time >= TIMESTAMPTZ '2026-12-01 00:00:00+03'
                      AND departure_time <  TIMESTAMPTZ '2029-01-01 00:00:00+00');
DELETE FROM app.trips
 WHERE departure_time >= TIMESTAMPTZ '2026-12-01 00:00:00+03'
   AND departure_time <  TIMESTAMPTZ '2029-01-01 00:00:00+00';

-- -----------------------------------------------------------------------------
-- Рейсы: 20 000 шт., шаг отправления 30 минут с 2027-01-01
-- -----------------------------------------------------------------------------
WITH route_pool AS (
    SELECT 1 AS branch_id, array_agg(id) AS ids FROM ref.routes
     WHERE number IN ('101','102','301','302','601','602')
    UNION ALL
    SELECT 2, array_agg(id) FROM ref.routes
     WHERE number IN ('201','202','401','402','501','502')
),
vehicle_pool AS (
    SELECT branch_id, array_agg(id) AS ids FROM app.vehicles GROUP BY branch_id
),
status_pool AS (
    SELECT ARRAY['scheduled','boarding','in_progress','completed','cancelled'] AS ids
)
INSERT INTO app.trips (branch_id, route_id, vehicle_id, departure_time, arrival_time, status)
SELECT b.branch_id,
       r.ids[1 + (n % array_length(r.ids, 1))],
       v.ids[1 + (n % array_length(v.ids, 1))],
       TIMESTAMP WITH TIME ZONE '2027-01-01 00:00:00+03' + (n * 30) * INTERVAL '1 minute',
       TIMESTAMP WITH TIME ZONE '2027-01-01 00:00:00+03' + (n * 30) * INTERVAL '1 minute'
           + (2 + (n % 6)) * INTERVAL '1 hour',
       s.ids[1 + (n % array_length(s.ids, 1))]
  FROM generate_series(1, 20000) AS n
  CROSS JOIN LATERAL (SELECT 1 + (n % 2) AS branch_id) AS b
  JOIN route_pool   r ON r.branch_id = b.branch_id
  JOIN vehicle_pool v ON v.branch_id = b.branch_id
 CROSS JOIN status_pool s;

-- -----------------------------------------------------------------------------
-- Билеты: 5 мест на каждый рейс (100 000 строк)
-- -----------------------------------------------------------------------------
WITH ticket_status AS (
    SELECT ARRAY['issued','paid','used','cancelled'] AS ids
)
INSERT INTO app.tickets (branch_id, trip_id, passenger_id, seat_number, price, status, issued_at)
SELECT t.branch_id,
       t.id,
       1 + (t.id + s.seat) % 12,
       s.seat,
       round(r.base_price * (0.70 + ((t.id + s.seat) % 30)::numeric / 100), 2),
       st.ids[1 + ((t.id + s.seat) % array_length(st.ids, 1))],
       t.departure_time - INTERVAL '10 days'
  FROM app.trips t
  JOIN ref.routes r ON r.id = t.route_id
  CROSS JOIN generate_series(1, 5) AS s(seat)
 CROSS JOIN ticket_status st
 WHERE t.departure_time >= TIMESTAMPTZ '2026-12-01 00:00:00+03'
   AND t.departure_time <  TIMESTAMPTZ '2029-01-01 00:00:00+00';

VACUUM (ANALYZE) app.trips;
VACUUM (ANALYZE) app.tickets;

BEGIN;

-- ТЕСТЫ

DROP INDEX IF EXISTS app.idx_tickets_branch_status_price;
DROP INDEX IF EXISTS app.idx_trips_branch_status_departure;
ANALYZE app.tickets;
ANALYZE app.trips;

-- до RLS: суперпользователь
\echo '=== 1: без индексов, ДО RLS ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT status, count(*) AS cnt, sum(price) AS total
  FROM app.tickets
 WHERE branch_id = 1 AND status <> 'cancelled'
 GROUP BY status;

\echo '=== 2: без индексов, ДО RLS ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT status, count(*) AS trips
  FROM app.trips
 WHERE branch_id = 1
   AND status <> 'cancelled'
   AND departure_time >= '2027-01-01' AND departure_time < '2028-01-01'
 GROUP BY status;

-- после RLS: филиальная роль
SET SESSION AUTHORIZATION reader_user;
SET ROLE app_reader_s1;
SELECT app.set_session_ctx(1);

\echo '=== 1: без индексов, ПОСЛЕ RLS ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT status, count(*) AS cnt, sum(price) AS total
  FROM app.tickets
 WHERE branch_id = 1 AND status <> 'cancelled'
 GROUP BY status;

\echo '=== 2: без индексов, ПОСЛЕ RLS ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT status, count(*) AS trips
  FROM app.trips
 WHERE branch_id = 1
   AND status <> 'cancelled'
   AND departure_time >= '2027-01-01' AND departure_time < '2028-01-01'
 GROUP BY status;

RESET ROLE;
RESET SESSION AUTHORIZATION;

-- индексы
CREATE INDEX IF NOT EXISTS idx_tickets_branch_status_price
    ON app.tickets (branch_id, status, price) WHERE status <> 'cancelled';
CREATE INDEX IF NOT EXISTS idx_trips_branch_status_departure
    ON app.trips (branch_id, status, departure_time);
ANALYZE app.tickets;
ANALYZE app.trips;

-- до RLS

\echo '=== 1: с индексами, ДО RLS ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT status, count(*) AS cnt, sum(price) AS total
  FROM app.tickets
 WHERE branch_id = 1 AND status <> 'cancelled'
 GROUP BY status;

\echo '=== 2: с индексами, ДО RLS ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT status, count(*) AS trips
  FROM app.trips
 WHERE branch_id = 1
   AND status <> 'cancelled'
   AND departure_time >= '2027-01-01' AND departure_time < '2028-01-01'
 GROUP BY status;

-- после RLS
SET SESSION AUTHORIZATION reader_user;
SET ROLE app_reader_s1;
SELECT app.set_session_ctx(1);

\echo '=== 1: с индексами, ПОСЛЕ RLS ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT status, count(*) AS cnt, sum(price) AS total
  FROM app.tickets
 WHERE branch_id = 1 AND status <> 'cancelled'
 GROUP BY status;

\echo '=== 2: с индексами, ПОСЛЕ RLS ==='
EXPLAIN (ANALYZE, BUFFERS)
SELECT status, count(*) AS trips
  FROM app.trips
 WHERE branch_id = 1
   AND status <> 'cancelled'
   AND departure_time >= '2027-01-01' AND departure_time < '2028-01-01'
 GROUP BY status;

RESET ROLE;
RESET SESSION AUTHORIZATION;

ROLLBACK;
