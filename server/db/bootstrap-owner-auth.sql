-- Run as the database provisioning administrator before CORE-02 migrations.
-- App login credentials and role membership are provisioned outside this script.
DO $role$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'pos_owner_auth') THEN
        CREATE ROLE pos_owner_auth NOLOGIN NOSUPERUSER
            NOCREATEDB NOCREATEROLE NOINHERIT NOREPLICATION NOBYPASSRLS;
    END IF;
    IF EXISTS (
        SELECT FROM pg_catalog.pg_roles
        WHERE rolname = 'pos_owner_auth'
          AND (rolsuper OR rolbypassrls OR rolcreatedb OR rolcreaterole
               OR rolreplication OR rolinherit OR rolcanlogin)
    ) OR EXISTS (
        SELECT FROM pg_catalog.pg_auth_members WHERE member = 'pos_owner_auth'::regrole
    ) THEN
        RAISE EXCEPTION 'Unexpected owner auth role privileges';
    END IF;
    EXECUTE format('GRANT CONNECT ON DATABASE %I TO pos_owner_auth', current_database());
END
$role$;

GRANT USAGE ON SCHEMA pos, pos_private TO pos_owner_auth;
