-- Run once per database as its provisioning administrator, before SQLx.
-- Login passwords are provisioned separately. Keep pos_health unchanged.
DO $bootstrap$
DECLARE
    role_name text;
BEGIN
    FOREACH role_name IN ARRAY ARRAY['pos_migrator', 'pos_runtime', 'pos_worker', 'pos_scope_reader']
    LOOP
        IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = role_name) THEN
            EXECUTE format(
                'CREATE ROLE %I %s NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOREPLICATION NOBYPASSRLS',
                role_name, CASE WHEN role_name = 'pos_migrator' THEN 'LOGIN' ELSE 'NOLOGIN' END
            );
        END IF;
        IF EXISTS (
            SELECT FROM pg_catalog.pg_roles
            WHERE rolname = role_name
              AND (rolsuper OR rolbypassrls OR rolcreatedb OR rolcreaterole OR rolreplication
                   OR rolinherit OR rolcanlogin <> (role_name = 'pos_migrator'))
        ) THEN
            RAISE EXCEPTION 'Unexpected role attributes for %', role_name;
        END IF;
    END LOOP;
    IF EXISTS (
        SELECT FROM pg_catalog.pg_auth_members
        WHERE member IN ('pos_runtime'::regrole, 'pos_worker'::regrole, 'pos_scope_reader'::regrole)
    ) THEN
        RAISE EXCEPTION 'Scoped group roles must not be members of any other role';
    END IF;
    EXECUTE format('REVOKE CONNECT, TEMPORARY ON DATABASE %I FROM PUBLIC', current_database());
    EXECUTE format('GRANT CONNECT ON DATABASE %I TO pos_migrator, pos_runtime, pos_worker',
                   current_database());
    EXECUTE format('ALTER ROLE pos_migrator IN DATABASE %I SET search_path = pos_migrations, pg_catalog',
                   current_database());
END
$bootstrap$;

GRANT pos_scope_reader TO pos_migrator WITH INHERIT FALSE, SET TRUE;

CREATE SCHEMA IF NOT EXISTS pos AUTHORIZATION pos_migrator;
CREATE SCHEMA IF NOT EXISTS pos_private AUTHORIZATION pos_migrator;
CREATE SCHEMA IF NOT EXISTS pos_migrations AUTHORIZATION pos_migrator;

DO $schemas$
BEGIN
    IF EXISTS (
        SELECT FROM pg_catalog.pg_namespace
        WHERE nspname IN ('pos', 'pos_private', 'pos_migrations')
          AND nspowner <> 'pos_migrator'::regrole
    ) THEN
        RAISE EXCEPTION 'CORE schemas must be owned by pos_migrator';
    END IF;
END
$schemas$;

REVOKE ALL ON SCHEMA pos, pos_private, pos_migrations FROM PUBLIC;
GRANT USAGE ON SCHEMA pos, pos_private TO pos_runtime, pos_worker, pos_scope_reader;
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
