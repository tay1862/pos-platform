-- Run after CORE-01 bootstrap and before the CORE-02 device-auth migration.
DO $role$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'pos_device_auth') THEN
        CREATE ROLE pos_device_auth NOLOGIN NOSUPERUSER
            NOCREATEDB NOCREATEROLE NOINHERIT NOREPLICATION NOBYPASSRLS;
    END IF;
    IF EXISTS (
        SELECT FROM pg_catalog.pg_roles
        WHERE rolname = 'pos_device_auth'
          AND (rolsuper OR rolbypassrls OR rolcreatedb OR rolcreaterole
               OR rolreplication OR rolinherit OR rolcanlogin)
    ) OR EXISTS (
        SELECT FROM pg_catalog.pg_auth_members WHERE member = 'pos_device_auth'::regrole
    ) THEN
        RAISE EXCEPTION 'Unexpected device authentication role privileges';
    END IF;
    EXECUTE format('GRANT CONNECT ON DATABASE %I TO pos_device_auth', current_database());
END
$role$;

GRANT USAGE ON SCHEMA pos, pos_private TO pos_device_auth;
