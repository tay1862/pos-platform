-- Private media references are canonical server-generated tenant/product paths.
-- Retained noncanonical references remain untouched, but cannot be newly set.
CREATE FUNCTION pos_private.product_media_key_matches(tenant uuid,product uuid,object_key text)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
  SELECT COALESCE(object_key~('^tenants/'||tenant::text||'/products/'||product::text||
    '/assets/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/thumbnail[.]jpg$')
    AND split_part(object_key,'/',6)<>'00000000-0000-0000-0000-000000000000',false)
$$;
REVOKE ALL ON FUNCTION pos_private.product_media_key_matches(uuid,uuid,text) FROM PUBLIC;

CREATE FUNCTION pos_private.guard_product_media_reference() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
    IF NEW.image_key IS NULL OR (TG_OP='UPDATE' AND NEW.image_key IS NOT DISTINCT FROM OLD.image_key) THEN
        RETURN NEW;
    END IF;
    IF NOT pos_private.product_media_key_matches(NEW.tenant_id,NEW.id,NEW.image_key) THEN
        RAISE EXCEPTION 'Unmanaged product media reference' USING ERRCODE='22023';
    END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION pos_private.guard_product_media_reference() FROM PUBLIC;
CREATE TRIGGER product_media_reference_guard BEFORE INSERT OR UPDATE OF image_key ON pos.products
    FOR EACH ROW EXECUTE FUNCTION pos_private.guard_product_media_reference();
