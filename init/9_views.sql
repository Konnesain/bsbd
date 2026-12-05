-- пассажиры
CREATE OR REPLACE VIEW app.passengers_view
WITH (security_invoker = true) AS
SELECT p.id,
       p.branch_id,
       p.surname,
       p.name,
       p.patronymic
FROM app.passengers p
WHERE p.branch_id = app.current_branch_id()
WITH CHECK OPTION;

-- билеты
CREATE OR REPLACE VIEW app.tickets_view
WITH (security_invoker = true) AS
SELECT t.id,
       t.branch_id,
       t.trip_id,
       t.passenger_id,
       t.seat_number,
       t.status
  FROM app.tickets t
  WHERE t.branch_id = app.current_branch_id()
WITH CHECK OPTION;

-- статистика по билетам
CREATE OR REPLACE VIEW app.tickets_statistics
WITH (security_barrier = true, security_invoker = true) AS
SELECT t.branch_id,
       t.status,
       count(*)        AS ticket_count,
       sum(t.price)    AS total_price,
       avg(t.price)    AS avg_price,
       min(t.price)    AS min_price,
       max(t.price)    AS max_price
  FROM app.tickets t
  WHERE t.status <> 'cancelled'
GROUP BY t.branch_id, t.status;

-- статистика по рейсам
CREATE OR REPLACE VIEW app.trips_statistics
WITH (security_barrier = true, security_invoker = true) AS
SELECT t.branch_id,
       t.status,
       count(*)                 AS trip_count,
       min(t.departure_time)    AS first_departure,
       max(t.departure_time)    AS last_departure
  FROM app.trips t
  WHERE t.status <> 'cancelled'
GROUP BY t.branch_id, t.status;

GRANT SELECT ON app.passengers_view TO app_reader_s1, app_reader_s2, auditor;
GRANT ALL ON app.passengers_view TO app_writer_s1, app_writer_s2;

GRANT SELECT ON app.tickets_view TO app_reader_s1, app_reader_s2, auditor;
GRANT ALL ON app.tickets_view TO app_writer_s1, app_writer_s2;

GRANT SELECT ON app.tickets_statistics TO app_reader_s1, app_reader_s2, auditor;
GRANT SELECT ON app.trips_statistics   TO app_reader_s1, app_reader_s2, auditor;