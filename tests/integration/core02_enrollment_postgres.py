"""Exercise CORE-02 authentication against a fresh, disposable PostgreSQL 17.12 cluster."""

import os
from urllib.parse import quote

import core01_postgres as core


def dsn(user, password, database):
    return (
        f"postgresql://{quote(user)}:{quote(password)}@{core.HOST}:{core.PORT}/"
        f"{database}?sslmode=disable"
    )


def main():
    assert core.HOST == "127.0.0.1", "Use a disposable loopback PostgreSQL cluster"
    core.value("postgres", "SHOW server_version_num;", 170012)
    admin_password = os.environ["PGPASSWORD"]
    core.prepare_roles()
    runtime = f"core02_enrollment_{core.SUFFIX}"
    bootstrap = (core.ROOT / "server/db/bootstrap-owner-enrollment.sql").read_text()

    device_bootstrap = (core.ROOT / "server/db/bootstrap-device-auth.sql").read_text()
    owner_bootstrap = (core.ROOT / "server/db/bootstrap-owner-auth.sql").read_text()
    for db in (core.CLEAN, core.UPGRADE):
        core.sql(db, bootstrap)
        core.sql(db, device_bootstrap)
        core.sql(db, owner_bootstrap)
        core.migrate(db, core.ROOT / "server/migrations")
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
    print(core.run(
        [
            "cargo", "test", "--manifest-path", str(core.ROOT / "server/Cargo.toml"),
            "--locked", "-p", "pos-api", "--test", "owner_auth", "--", "--ignored",
        ],
        env=env,
    ))
    print("PASS CORE-02 Owner passkey, web scope and rotation, CSRF and step-up, device issue and revoke, and two-proof recovery")


if __name__ == "__main__":
    main()
