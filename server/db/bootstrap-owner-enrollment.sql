-- Run as the database provisioning administrator before CORE-02 migrations.
-- App login credentials and role membership are provisioned outside this script.
DO $role$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = 'pos_owner_enrollment') THEN
        CREATE ROLE pos_owner_enrollment NOLOGIN NOSUPERUSER
            NOCREATEDB NOCREATEROLE NOINHERIT NOREPLICATION NOBYPASSRLS;
    END IF;
    IF EXISTS (
        SELECT FROM pg_catalog.pg_roles
        WHERE rolname = 'pos_owner_enrollment'
          AND (rolsuper OR rolbypassrls OR rolcreatedb OR rolcreaterole
               OR rolreplication OR rolinherit OR rolcanlogin)
    ) OR EXISTS (
        SELECT FROM pg_catalog.pg_auth_members WHERE member = 'pos_owner_enrollment'::regrole
    ) THEN
        RAISE EXCEPTION 'Unexpected owner enrollment role privileges';
    END IF;
    EXECUTE format('GRANT CONNECT ON DATABASE %I TO pos_owner_enrollment', current_database());
END
$role$;

GRANT USAGE ON SCHEMA pos, pos_private TO pos_owner_enrollment;
