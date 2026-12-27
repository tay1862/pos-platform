-- Synthetic development login for FND-01 connectivity probes.
-- CORE-01 owns application roles, migrations and row-level security.
CREATE ROLE pos_health LOGIN PASSWORD 'pos_health' NOSUPERUSER NOCREATEDB NOCREATEROLE NOBYPASSRLS;
REVOKE CONNECT, TEMPORARY ON DATABASE pos_dev FROM PUBLIC;
GRANT CONNECT ON DATABASE pos_dev TO pos_health;
