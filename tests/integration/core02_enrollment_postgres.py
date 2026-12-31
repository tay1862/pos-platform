"""Exercise CORE-02 authentication against a fresh, disposable PostgreSQL 17.12 cluster."""

import argparse
import os
from pathlib import Path
import shutil
import tempfile
from urllib.parse import quote

import core01_postgres as core


def dsn(user, password, database):
    return (
        f"postgresql://{quote(user)}:{quote(password)}@{core.HOST}:{core.PORT}/"
        f"{database}?sslmode=disable"
    )



def upgrade_existing_pin(db, migrations):
    # Retain credentials and outstanding grants from the previous review candidate.
    with tempfile.TemporaryDirectory(prefix="core02-before-pin-lifecycle-") as directory:
        history = Path(directory)
        for migration in migrations.glob("*.sql"):
            if migration.name.split("_", 1)[0] < "202612270014":
                shutil.copyfile(migration, history / migration.name)
        core.migrate(db, history)

    tenant, store, user, member, device, code, session = map(core.id_, range(91, 98))
    core.sql(db, f"""
        INSERT INTO pos.users (id, status) VALUES ({user}, 'ACTIVE');
        INSERT INTO pos.tenants (id, name, status) VALUES ({tenant}, 'Synthetic retained tenant', 'ACTIVE');
        INSERT INTO pos.stores (tenant_id, id, name, timezone, day_cutoff, status)
          VALUES ({tenant}, {store}, 'Synthetic retained store', 'Asia/Vientiane', '00:00', 'ACTIVE');
        INSERT INTO pos.memberships (tenant_id, id, user_id, role, display_name, status)
          VALUES ({tenant}, {member}, {user}, 'STAFF', 'Synthetic retained employee', 'ACTIVE');
        INSERT INTO pos.store_memberships (tenant_id, store_id, membership_id) VALUES ({tenant}, {store}, {member});
        INSERT INTO pos.employee_credentials (tenant_id, membership_id, pin_verifier)
          VALUES ({tenant}, {member}, 'synthetic retained verifier');
        INSERT INTO pos.activation_codes (tenant_id, store_id, id, membership_id, token_hash, expires_at)
          VALUES ({tenant}, {store}, {code}, {member}, decode(repeat('11', 32), 'hex'), now() + INTERVAL '15 minutes');
        INSERT INTO pos.devices (tenant_id, store_id, id, membership_id, name, platform, status)
          VALUES ({tenant}, {store}, {device}, {member}, 'Synthetic retained device', 'android', 'ACTIVE');
        INSERT INTO pos.device_sessions (tenant_id, store_id, id, device_id, membership_id, refresh_token_hash, family_id,
            expires_at, access_token_hash, access_expires_at, issued_auth_version)
          VALUES ({tenant}, {store}, {session}, {device}, {member}, decode(repeat('22', 32), 'hex'), {session},
            now() + INTERVAL '30 days', decode(repeat('33', 32), 'hex'), now() + INTERVAL '15 minutes', 1);
    """)
    core.migrate(db, migrations)
    core.value(db, f"SELECT credential_version FROM pos.employee_credentials WHERE membership_id = {member};", 1)
    core.value(db, f"SELECT pin_verifier FROM pos.employee_credentials WHERE membership_id = {member};", "synthetic retained verifier")
    core.value(db, f"SELECT pin_version FROM pos.activation_codes WHERE id = {code} AND used_at IS NULL;", 1)
    core.value(db, f"SELECT pin_version FROM pos.device_sessions WHERE id = {session} AND revoked_at IS NULL;", 1)
    core.value(db, f"SELECT count(*) FROM pos_private.device_pin_limits WHERE device_id = {device};", 0)
    print("PASS CORE-02 upgrade retains prior PIN verifier, unused activation and active device session")


def invalid_auth_logins(database):
    cases = (
        ("mixed_enrollment", "pos_owner_enrollment", "GRANT pos_owner_auth TO {login} WITH INHERIT FALSE, SET FALSE;"),
        ("enrollment_column", "pos_owner_enrollment", "GRANT SELECT (password_verifier) ON pos.owner_credentials TO {login};"),
        ("device_column", "pos_device_auth", "GRANT SELECT (password_verifier) ON pos.owner_credentials TO {login};"),
        ("owner_column", "pos_owner_auth", "GRANT SELECT (id) ON pos.tickets TO {login};"),
    )
    logins = {}
    for label, role, extra_grant in cases:
        login = f"core02_{label}_{core.SUFFIX}"
        core.sql(database, f"CREATE ROLE {login} LOGIN PASSWORD '{core.PASSWORD}'; "
                 f"GRANT {role} TO {login} WITH INHERIT TRUE, SET FALSE; "
                 + extra_grant.format(login=login))
        logins[f"CORE02_{label.upper()}_DSN"] = dsn(login, core.PASSWORD, database)
    return logins


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--browser", action="store_true", help="also run the Chromium and WebAuthn compatibility test")
    args = parser.parse_args()
    assert core.HOST == "127.0.0.1", "Use a disposable loopback PostgreSQL cluster"
    core.value("postgres", "SHOW server_version_num;", 170012)
    admin_password = os.environ["PGPASSWORD"]
    core.prepare_roles()
    runtime = f"core02_enrollment_{core.SUFFIX}"
    bootstrap = (core.ROOT / "server/db/bootstrap-owner-enrollment.sql").read_text()

    device_bootstrap = (core.ROOT / "server/db/bootstrap-device-auth.sql").read_text()
    owner_bootstrap = (core.ROOT / "server/db/bootstrap-owner-auth.sql").read_text()
    migrations = core.ROOT / "server/migrations"
    core_bootstrap = (core.ROOT / "server/db/bootstrap-core-01.sql").read_text()
    core.sql(core.RESTORE, core_bootstrap)
    for db in (core.CLEAN, core.UPGRADE, core.RESTORE):
        core.sql(db, bootstrap)
        core.sql(db, device_bootstrap)
        core.sql(db, owner_bootstrap)
    core.migrate(core.CLEAN, migrations)
    core.migrate(core.UPGRADE, migrations)
    upgrade_existing_pin(core.RESTORE, migrations)
    core.value(core.UPGRADE, "SELECT id FROM public.fnd01_upgrade_marker;", 17)

    core.sql(
        "postgres",
        f"CREATE ROLE {runtime} LOGIN PASSWORD '{core.PASSWORD}'; "
        f"GRANT pos_owner_enrollment TO {runtime} WITH INHERIT TRUE, SET FALSE;",
    )
    env = dict(
        os.environ,
        CORE02_ADMIN_DSN=dsn(core.ADMIN, admin_password, core.UPGRADE),
        CORE02_ENROLLMENT_DSN=dsn(runtime, core.PASSWORD, core.UPGRADE),
    )
    output = core.run(
        [
            "cargo", "test", "--manifest-path", str(core.ROOT / "server/Cargo.toml"),
            "--locked", "-p", "pos-api", "--test", "owner_enrollment", "--", "--ignored",
        ],
        env=env,
    )
    print(output)
    print("PASS CORE-02 enrollment on clean and retained FND-01 schema; real PostgreSQL auth-route tests")
    device_runtime = f"core02_device_{core.SUFFIX}"
    core.sql(
        "postgres",
        f"CREATE ROLE {device_runtime} LOGIN PASSWORD '{core.PASSWORD}'; "
        f"GRANT pos_device_auth TO {device_runtime} WITH INHERIT TRUE, SET FALSE;",
    )
    env["CORE02_DEVICE_DSN"] = dsn(device_runtime, core.PASSWORD, core.UPGRADE)
    print(core.run(
        [
            "cargo", "test", "--manifest-path", str(core.ROOT / "server/Cargo.toml"),
            "--locked", "-p", "pos-api", "--test", "device_auth", "--", "--ignored",
        ],
        env=env,
    ))
    print("PASS CORE-02 native activation, PIN limits, scope, rotation and revocation")

    owner_runtime = f"core02_owner_{core.SUFFIX}"
    core.sql(
        "postgres",
        f"CREATE ROLE {owner_runtime} LOGIN PASSWORD '{core.PASSWORD}'; "
        f"GRANT pos_owner_auth TO {owner_runtime} WITH INHERIT TRUE, SET FALSE;",
    )
    env["CORE02_OWNER_DSN"] = dsn(owner_runtime, core.PASSWORD, core.UPGRADE)
    env.update(invalid_auth_logins(core.UPGRADE))
    print(core.run(
        [
            "cargo", "test", "--manifest-path", str(core.ROOT / "server/Cargo.toml"),
            "--locked", "-p", "pos-api", "--test", "owner_auth", "--", "--ignored", "--nocapture",
        ],
        env=env,
    ))
    print("PASS CORE-02 auth login privilege checks, Owner passkey, web scope and rotation, CSRF and step-up, device issue and revoke, employee PIN enrollment and reset, and two-proof recovery")

    if args.browser:
        with tempfile.TemporaryDirectory(prefix="core02-browser-") as temporary:
            env["CORE02_BROWSER_TEMP"] = temporary
            if os.environ.get("POS_TEST_OWNER_WEB_DIST"):
                env["CORE02_CATALOG_DSN"] = dsn(core.APP, core.PASSWORD, core.UPGRADE)
            print(core.run(
                [
                    "cargo", "test", "--manifest-path", str(core.ROOT / "server/Cargo.toml"),
                    "--locked", "-p", "pos-api", "--test", "owner_browser", "--", "--ignored", "--nocapture",
                ],
                env=env,
            ))
        print("PASS CORE-02 real Chromium WebAuthn and browser session boundary")


if __name__ == "__main__":
    main()
