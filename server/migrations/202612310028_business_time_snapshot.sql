-- Version the store-local business date inputs without rewriting historical receipts.
ALTER TABLE pos.stores
    ADD COLUMN business_time_version bigint NOT NULL DEFAULT 1
    CHECK (business_time_version BETWEEN 1 AND 9007199254740991);

CREATE FUNCTION pos_private.version_store_business_time() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF NEW.business_time_version IS DISTINCT FROM OLD.business_time_version THEN
        RAISE EXCEPTION 'Business-time version is derived from store settings' USING ERRCODE = '55000';
    END IF;
    IF ROW(OLD.timezone, OLD.day_cutoff) IS DISTINCT FROM ROW(NEW.timezone, NEW.day_cutoff) THEN
        NEW.business_time_version := OLD.business_time_version + 1;
    END IF;
    RETURN NEW;
END
$$;
REVOKE ALL ON FUNCTION pos_private.version_store_business_time() FROM PUBLIC;
CREATE TRIGGER store_business_time_version BEFORE UPDATE OF timezone, day_cutoff, business_time_version
    ON pos.stores FOR EACH ROW EXECUTE FUNCTION pos_private.version_store_business_time();
