-- psql -h 127.0.0.1 -p 6000 -d transport -U postgres -f tests/test_view_access.sql

\set ON_ERROR_STOP on
\pset pager off

-- 1 попытка обхода WITH CHECK OPTION
BEGIN;
SET SESSION AUTHORIZATION writer_user;
SET ROLE app_writer_s1;

DO $$
BEGIN
    UPDATE app.passengers_view SET branch_id = 2 WHERE branch_id = 1;
    RAISE EXCEPTION '1 - FAIL: изменение филиала через view разрешено';
EXCEPTION WHEN insufficient_privilege OR with_check_option_violation THEN
    RAISE NOTICE '1 - PASS: изменить филиал через view не удалось: %', SQLERRM;
END $$;

ROLLBACK;

-- =============================================================================
-- Кейс 2. Попытка получить детали через SECURITY BARRIER VIEW — только агрегаты
-- =============================================================================
BEGIN;
SET SESSION AUTHORIZATION reader_user;
SET ROLE app_reader_s1;

-- 2 попытка получения деталей через SECURITY BARRIER VIEW
DO $$
BEGIN
    PERFORM count(*) FROM app.tickets_statistics WHERE seat_number = 5;
    RAISE EXCEPTION '2 - FAIL: деталь seat_number оказалась доступна';
EXCEPTION WHEN undefined_column THEN
    RAISE NOTICE '2 - PASS: деталь seat_number недоступна: %', SQLERRM;
END $$;

ROLLBACK;

-- 3 при изменении строки запись в row_change_log
BEGIN;

CREATE TEMP TABLE t3_before AS
SELECT count(*) AS n FROM audit.row_change_log;

SET SESSION AUTHORIZATION writer_user;
SET ROLE app_writer_s1;

-- обновление фамилии
DO $$
DECLARE v_rows INTEGER;
BEGIN
    UPDATE app.passengers SET surname = 'Измененный'
    WHERE id = 1;
    EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION '3 - FAIL: не удалось обновить строку: %', SQLERRM;
END $$;

RESET ROLE;
RESET SESSION AUTHORIZATION;
SET SESSION AUTHORIZATION auditor_user;
SET ROLE auditor;

DO $$
DECLARE
    v_surname audit.row_change_log%ROWTYPE;
BEGIN
    SELECT * INTO v_surname
    FROM audit.row_change_log
    WHERE table_name = 'passengers' AND operation = 'UPDATE'
    ORDER BY id DESC LIMIT 1;

    IF v_surname.old_data ->> 'surname' <> 'Иванов'
       OR v_surname.new_data ->> 'surname' <> 'Измененный'
    THEN
        RAISE EXCEPTION '3 - FAIL: запись журнала некорректна: old.surname=%, new.surname=%',
            v_surname.old_data ->> 'surname', v_surname.new_data ->> 'surname';
    END IF;
END $$;

RESET ROLE;
RESET SESSION AUTHORIZATION;

DO $$
DECLARE v_before INTEGER; v_new INTEGER;
BEGIN
    SELECT n INTO v_before FROM t3_before;
    SELECT count(*) - v_before INTO v_new FROM audit.row_change_log;
    IF v_new <> 1 THEN
        RAISE EXCEPTION '3 - FAIL: в журнал добавилось % записей, ожидалось 1', v_new;
    END IF;
    RAISE NOTICE '3 PASS: в таблицу добавилась запись об изменении';
END $$;

ROLLBACK;

-- удаление строки не из своего сегмента
BEGIN;

SET SESSION AUTHORIZATION writer_user;
SET ROLE app_writer_s1;

DO $$
DECLARE v_rows INTEGER;
BEGIN
    DELETE FROM app.tickets_view WHERE branch_id = 2;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
    IF v_rows <> 0 THEN
        RAISE EXCEPTION '4 - FAIL: удалено % строк чужого сегмента', v_rows;
    END IF;
    RAISE NOTICE '4 - PASS: не удалось удалить строки чужого сегмента';
END $$;

ROLLBACK;

\echo 'Все тесты пройдены'
