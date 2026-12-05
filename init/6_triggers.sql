CREATE OR REPLACE FUNCTION audit.log_user_login()
RETURNS event_trigger
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
    INSERT INTO audit.login_log (username, client_ip)
    VALUES (session_user, inet_client_addr());
END;
$$;

CREATE EVENT TRIGGER log_login_trigger ON login
EXECUTE FUNCTION audit.log_user_login();

-- л4
CREATE OR REPLACE FUNCTION audit.mask_jsonb(p_data JSONB, p_sensitive TEXT[])
RETURNS JSONB
LANGUAGE plpgsql
IMMUTABLE
SET search_path = pg_catalog
AS $$
DECLARE
    v_col     TEXT;
    v_val     TEXT;
    v_result  JSONB := p_data;
BEGIN
    IF p_data IS NULL OR p_sensitive IS NULL THEN
        RETURN NULL;
    END IF;

    FOREACH v_col IN ARRAY p_sensitive LOOP
        IF v_result ? v_col THEN
            v_val := v_result ->> v_col;
            
            v_result := jsonb_set(
                v_result,
                ARRAY[v_col],
                CASE 
                    WHEN v_val IS NULL THEN 'null'::jsonb 
                    ELSE to_jsonb('md5:' || md5(v_val)) 
                END
            );
        END IF;
    END LOOP;

    RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION audit.log_row_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, audit, app
AS $$
DECLARE
    v_sensitive TEXT[] := ARRAY[]::TEXT[];
    v_old_raw   JSONB;
    v_new_raw   JSONB;
    v_old       JSONB := NULL;
    v_new       JSONB := NULL;
    v_changed   TEXT[];
    v_role      NAME := COALESCE(NULLIF(current_setting('role', true), 'none'), session_user);
BEGIN
    IF TG_OP = 'UPDATE' AND to_jsonb(OLD) IS NOT DISTINCT FROM to_jsonb(NEW) THEN
        RETURN NULL;
    END IF;

    IF TG_OP IN ('UPDATE', 'DELETE') THEN
        v_old_raw := to_jsonb(OLD);
    END IF;
    IF TG_OP IN ('UPDATE', 'INSERT') THEN
        v_new_raw := to_jsonb(NEW);
    END IF;

    IF TG_ARGV[0] IS NOT NULL AND btrim(TG_ARGV[0]) <> '' THEN
        SELECT array_agg(x)
        INTO v_sensitive
        FROM unnest(string_to_array(TG_ARGV[0], ',')) AS x
        WHERE x <> '';
    END IF;

    v_old := audit.mask_jsonb(v_old_raw, v_sensitive);
    v_new := audit.mask_jsonb(v_new_raw, v_sensitive);

    INSERT INTO audit.row_change_log
        (schema_name, table_name, operation, changed_by,
        changed_role, old_data, new_data)
    VALUES
        (TG_TABLE_SCHEMA, TG_TABLE_NAME, TG_OP,
        session_user, v_role, v_old, v_new);
    RETURN NULL;
END;
$$;

-- изменение пассажиров
CREATE TRIGGER trg_passengers_row_change
    AFTER UPDATE OR DELETE ON app.passengers
    FOR EACH ROW
    EXECUTE FUNCTION audit.log_row_change('phone, email');

-- изменение билетов
CREATE TRIGGER trg_tickets_row_change
    AFTER UPDATE OR DELETE ON app.tickets
    FOR EACH ROW
    EXECUTE FUNCTION audit.log_row_change('price');

-- изменение рейсов
CREATE TRIGGER trg_trips_row_change
    AFTER UPDATE OR DELETE ON app.trips
    FOR EACH ROW
    EXECUTE FUNCTION audit.log_row_change();