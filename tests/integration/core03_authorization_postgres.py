"""CORE-03 authorization checks using a disposable loopback PostgreSQL cluster."""

from concurrent.futures import ThreadPoolExecutor
import os
from threading import Barrier

import core01_postgres as core
from core02_enrollment_postgres import dsn


def owner_guard(db):
    tenant, second_tenant, owner, other, membership, second, other_tenant = map(
        core.id_, range(301, 308)
    )
    core.sql(db, f"""
        INSERT INTO pos.tenants (id, name, status) VALUES
          ({tenant}, 'Synthetic business', 'ACTIVE'), ({second_tenant}, 'Other business', 'ACTIVE');
        INSERT INTO pos.users (id, status) VALUES ({owner}, 'ACTIVE'), ({other}, 'ACTIVE');
        INSERT INTO pos.memberships (tenant_id, id, user_id, role, status, display_name) VALUES
          ({tenant}, {membership}, {owner}, 'OWNER', 'ACTIVE', 'Original'),
          ({second_tenant}, {other_tenant}, {owner}, 'OWNER', 'ACTIVE', 'Same owner, second business');
    """)
    original = f"WHERE (tenant_id, id) = ({tenant}, {membership})"
    core.sql(db, f"UPDATE pos.memberships SET status = 'INACTIVE' {original};", error="23514")
    core.sql(db, f"UPDATE pos.memberships SET role = 'STAFF' {original};", error="23514")
    core.sql(db, f"DELETE FROM pos.memberships {original};", error="23514")
    core.sql(db, f"""
        INSERT INTO pos.memberships (tenant_id, id, user_id, role, status, display_name)
        VALUES ({tenant}, {second}, {other}, 'OWNER', 'ACTIVE', 'Other owner');
    """)
    core.sql(db, f"UPDATE pos.users SET status = 'DISABLED' WHERE id = {owner};", error="23514")
    core.value(db, f"SELECT status FROM pos.users WHERE id = {owner};", "ACTIVE")
    core.sql(db, f"UPDATE pos.memberships SET status = 'INACTIVE' {original};")
    core.sql(db, f"UPDATE pos.memberships SET status = 'ACTIVE' {original};")
    active_count = (f"SELECT count(*) FROM pos.memberships WHERE tenant_id = {tenant} "
                    "AND role = 'OWNER' AND status = 'ACTIVE';")
    core.sql(db, f"UPDATE pos.memberships SET status = 'INACTIVE' WHERE tenant_id = {tenant};",
             error="23514")
    core.value(db, active_count, 2)

    for isolation in ("READ COMMITTED", "REPEATABLE READ"):
        started = Barrier(2, timeout=10)

        def remove_owner(member):
            started.wait()
            try:
                core.sql(db, f"""
                    BEGIN ISOLATION LEVEL {isolation};
                    UPDATE pos.memberships SET status = 'INACTIVE'
                    WHERE (tenant_id, id) = ({tenant}, {member});
                    COMMIT;
                """)
            except AssertionError as rejected:
                assert "23514:" in str(rejected) or "40001:" in str(rejected), rejected
                return False
            return True

        with ThreadPoolExecutor(max_workers=2) as tasks:
            outcomes = list(tasks.map(remove_owner, (membership, second)))
        assert sorted(outcomes) == [False, True], outcomes
        core.value(db, active_count, 1)
        core.sql(db, f"UPDATE pos.memberships SET status = 'ACTIVE' WHERE tenant_id = {tenant};")

    core.value(db, "SELECT has_table_privilege('pos_runtime', "
                   "'pos_private.owner_change_locks', 'UPDATE');", "f")
    core.value(db, "SELECT has_function_privilege('pos_runtime', "
                   "'pos_private.lock_owner_change(text,uuid)', 'EXECUTE');", "f")
    print("PASS last Owner protection on disable, demotion, deletion, multi-owner changes, "
          "shared user accounts and concurrent removal at two isolation levels")


def main():
    assert core.HOST == "127.0.0.1", "Use a disposable loopback PostgreSQL cluster"
    core.value("postgres", "SHOW server_version_num;", 170012)
    core.prepare_roles()
    for adapter in ("owner-enrollment", "device-auth", "owner-auth"):
        core.sql(core.UPGRADE, (core.ROOT / f"server/db/bootstrap-{adapter}.sql").read_text())
    core.migrate(core.UPGRADE, core.ROOT / "server/migrations")
    core.value(core.UPGRADE, "SELECT id FROM public.fnd01_upgrade_marker;", 17)
    owner_guard(core.UPGRADE)
    device_login = f"core03_device_{core.SUFFIX}"
    core.sql("postgres", f"""
        CREATE ROLE {device_login} LOGIN PASSWORD '{core.PASSWORD}';
        GRANT pos_device_auth TO {device_login} WITH INHERIT TRUE, SET FALSE;
    """)
    env = dict(
        os.environ,
        CORE03_ADMIN_DSN=dsn(core.ADMIN, os.environ["PGPASSWORD"], core.UPGRADE),
        CORE03_RUNTIME_DSN=dsn(core.APP, core.PASSWORD, core.UPGRADE),
        CORE03_DEVICE_DSN=dsn(device_login, core.PASSWORD, core.UPGRADE),
    )
    print(core.run([
        "cargo", "test", "--manifest-path", str(core.ROOT / "server/Cargo.toml"),
        "--locked", "-p", "pos-api", "--test", "core03_authorization", "--", "--ignored",
    ], env=env))
    print("PASS real PostgreSQL staff grants, Kitchen station and printer scope, and permission epoch rotation")


if __name__ == "__main__":
    main()
