"""CORE-01 acceptance checks for a dedicated, empty PostgreSQL 17.12 test cluster.

The administrator uses libpq PG* variables. Test logins have generated passwords.
This suite creates databases and roles. Never target a shared or production cluster.
"""
import os
from pathlib import Path
import re
import secrets
import shutil
import subprocess
import tempfile
from urllib.parse import quote

ROOT = Path(__file__).resolve().parents[2]
PORT = os.environ.get("PGPORT", "5432")
HOST = os.environ.get("PGHOST", "127.0.0.1")
ADMIN = os.environ.get("PGUSER", "postgres")
APP = "core01_test_app"
WORKER = "core01_test_worker"
MIGRATOR = "pos_migrator"
PASSWORD = secrets.token_hex(24)
PG_TOOL_CONTAINER = os.environ.get("POS_CORE01_PG_CONTAINER")
SUFFIX = secrets.token_hex(4)
CLEAN, UPGRADE, RESTORE = (f"core01_{phase}_{SUFFIX}" for phase in ("clean", "upgrade", "restore"))


def run(args, *, source=None, env=None, error=None, text=True):
    result = subprocess.run(
        args, input=source, env=env, text=text, capture_output=True, timeout=90, check=False
    )
    if error is None and result.returncode:
        raise AssertionError(f"{args[0]} exited {result.returncode}: {(result.stderr or result.stdout).strip()}")
    if error is not None and (not result.returncode or f":  {error}:" not in result.stderr):
        raise AssertionError(f"Expected SQLSTATE {error}, got {result.stderr.strip()} / {result.stdout.strip()}")
    return result.stdout.strip() if text else result.stdout


def pg_tool(name, *args):
    if not PG_TOOL_CONTAINER:
        return [name, *args]
    return [
        "docker", "exec", "-i",
        "--env", "PGHOST=127.0.0.1",
        "--env", "PGPORT=5432",
        "--env", "PGUSER",
        "--env", "PGPASSWORD",
        PG_TOOL_CONTAINER, name, *args,
    ]


def sql(db, statement, user=ADMIN, *, error=None):
    env = dict(os.environ, PGHOST=HOST, PGPORT=PORT, PGUSER=user)
    if user != ADMIN:
        env["PGPASSWORD"] = "pos_health" if user == "pos_health" else PASSWORD
    return run(
        pg_tool("psql", "-X", "--no-password", "-Atq", "--set=ON_ERROR_STOP=1", db),
        source="\\set VERBOSITY verbose\n" + statement,
        env=env,
        error=error,
    )


def value(db, statement, expected, user=ADMIN):
    actual = sql(db, statement, user)
    if actual != str(expected):
        raise AssertionError(f"{statement.strip()} expected {expected!r}; got {actual!r}")


def migrate(db, source):
    env = dict(
        os.environ,
        DATABASE_URL=f"postgresql://{MIGRATOR}:{quote(PASSWORD)}@{HOST}:{PORT}/{db}",
    )
    run(["sqlx", "migrate", "run", "--source", str(source)], env=env)


def id_(number):
    return f"'00000000-0000-4000-8000-{number:012d}'"


A, B, S1, S2, MEMBER, CATALOG, USER1, USER2, KITCHEN, STAFF = map(id_, range(1, 11))
TX = f"""
    BEGIN;
    SET LOCAL app.tenant_id = {A};
    SET LOCAL app.store_id = {S1};
    SET LOCAL app.membership_id = {MEMBER};
    SET LOCAL app.user_id = {USER1};
"""


def scoped(db, statement, user=APP, *, error=None, context=TX):
    return sql(db, context + statement + "; COMMIT;", user, error=error)


def prepare_roles():
    # Fresh disposable cluster. No existing login or password is replaced.
    value(
        "postgres",
        "SELECT count(*) FROM pg_roles WHERE rolname IN "
        "('pos_health','pos_migrator','pos_scope_reader','pos_runtime','pos_worker',"
        "'core01_test_app','core01_test_worker');",
        0,
    )
    for db in (CLEAN, UPGRADE, RESTORE):
        sql("postgres", f"CREATE DATABASE {db};")
    # Keep the canonical FND-01 SQL verbatim apart from the disposable database name.
    baseline = (ROOT / "deploy/compose/init-postgres.sql").read_text()
    sql(UPGRADE, baseline.replace("ON DATABASE pos_dev ", f"ON DATABASE {UPGRADE} "))
    value(UPGRADE, "SELECT 1;", 1, "pos_health")
    sql(UPGRADE, "CREATE TABLE public.fnd01_upgrade_marker (id integer PRIMARY KEY); "
        "INSERT INTO public.fnd01_upgrade_marker VALUES (17);")
    bootstrap = (ROOT / "server/db/bootstrap-core-01.sql").read_text()
    for db in (CLEAN, UPGRADE):
        sql(db, bootstrap)
    sql(
        "postgres",
        f"""
        ALTER ROLE pos_migrator PASSWORD '{PASSWORD}';
        CREATE ROLE {APP} LOGIN PASSWORD '{PASSWORD}';
        CREATE ROLE {WORKER} LOGIN PASSWORD '{PASSWORD}';
        GRANT pos_runtime TO {APP} WITH SET FALSE;
        GRANT pos_worker TO {WORKER} WITH SET FALSE;
        """,
    )


def inventory(db):
    blueprint = (ROOT / "docs/blueprint/POS_Master_Blueprint_v1.0.md").read_text()
    dictionary = blueprint.split("### 11.1 ", 1)[1].split("### 11.4 ", 1)[0]
    expected = sorted(re.findall(r"^\| ([a-z_]+) / [GST]", dictionary, re.MULTILINE))
    actual = sql(db, "SELECT tablename FROM pg_tables WHERE schemaname='pos' ORDER BY tablename;")
    assert len(expected) == 69 and actual.splitlines() == expected, (
        sorted(set(expected) - set(actual.splitlines())),
        sorted(set(actual.splitlines()) - set(expected)),
    )
    value(
        db,
        """SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
        WHERE n.nspname='pos' AND c.relkind='r' AND c.relrowsecurity AND c.relforcerowsecurity;""",
        67,
    )
    value(db, "SELECT count(*) FROM pos_migrations._sqlx_migrations WHERE success;", 7)
    value(
        db,
        """SELECT count(*) FROM pg_roles WHERE rolname IN
        ('pos_migrator','pos_runtime','pos_worker','pos_scope_reader','core01_test_app','core01_test_worker')
        AND NOT rolsuper AND NOT rolbypassrls AND NOT rolcreaterole;""",
        6,
    )
    value(db, "SELECT pg_has_role('core01_test_app','pos_migrator','MEMBER');", "f")
    value(db, "SELECT pg_has_role('core01_test_worker','pos_scope_reader','MEMBER');", "f")
    value(db, "SELECT has_schema_privilege('core01_test_app','pos','CREATE');", "f")
    value(db, "SELECT has_table_privilege('core01_test_app','pos.tickets','TRUNCATE');", "f")


def seed(db):
    sql(db, f"""
        INSERT INTO pos.users (id, status) VALUES ({USER1}, 'ACTIVE'), ({USER2}, 'ACTIVE'),
            ({KITCHEN}, 'ACTIVE'), ({STAFF}, 'ACTIVE');
        INSERT INTO pos.owner_credentials (user_id, password_verifier) VALUES ({USER1}, 'synthetic-verifier');
        INSERT INTO pos.tenants (id, name, status) VALUES ({A}, 'Synthetic A', 'ACTIVE'), ({B}, 'Synthetic B', 'ACTIVE');
        INSERT INTO pos.stores (tenant_id, id, name, timezone, day_cutoff, status) VALUES
            ({A}, {S1}, 'A1', 'Asia/Vientiane', '04:00', 'ACTIVE'),
            ({A}, {S2}, 'A2', 'Asia/Vientiane', '04:00', 'ACTIVE'),
            ({B}, {S1}, 'B1', 'Asia/Vientiane', '04:00', 'ACTIVE');
        INSERT INTO pos.memberships (tenant_id, id, user_id, role, display_name, status) VALUES
            ({A}, {MEMBER}, {USER1}, 'OWNER', 'A owner', 'ACTIVE'),
            ({B}, {MEMBER}, {USER2}, 'OWNER', 'B owner', 'ACTIVE'),
            ({A}, {KITCHEN}, {KITCHEN}, 'KITCHEN', 'Kitchen', 'ACTIVE'),
            ({A}, {STAFF}, {STAFF}, 'STAFF', 'Staff', 'ACTIVE');
        INSERT INTO pos.store_memberships (tenant_id, store_id, membership_id) VALUES
            ({A}, {S1}, {MEMBER}), ({B}, {S1}, {MEMBER}), ({A}, {S1}, {KITCHEN}), ({A}, {S1}, {STAFF});
        INSERT INTO pos.employee_credentials (tenant_id, membership_id, pin_verifier)
          VALUES ({A}, {STAFF}, 'synthetic-verifier');
        INSERT INTO pos.categories (tenant_id, id, name) VALUES
            ({A}, {CATALOG}, 'A catalog'), ({B}, {CATALOG}, 'B catalog'), ({B}, {id_(30)}, 'B only');
        INSERT INTO pos.tickets (tenant_id, store_id, id, name, normalized_name, opened_by) VALUES
            ({A}, {S1}, {id_(21)}, 'A1 ticket', 'a1 ticket', {MEMBER}),
            ({A}, {S2}, {id_(21)}, 'A2 ticket', 'a2 ticket', {MEMBER}),
            ({B}, {S1}, {id_(21)}, 'B1 ticket', 'b1 ticket', {MEMBER}),
            ({A}, {S2}, {id_(22)}, 'A2 only', 'a2 only', {MEMBER});
        INSERT INTO pos.store_event_stream
            (tenant_id, store_id, cursor, event_id, event_type, aggregate_id, aggregate_version, audience, payload)
          VALUES ({A}, {S1}, 1, {id_(51)}, 'fixture', {id_(21)}, 1, '{{}}', '{{}}'),
                 ({A}, {S2}, 1, {id_(51)}, 'fixture', {id_(21)}, 1, '{{}}', '{{}}'),
                 ({B}, {S1}, 1, {id_(51)}, 'fixture', {id_(21)}, 1, '{{}}', '{{}}');
        INSERT INTO pos.outbox_events (tenant_id,store_id,id,event_id,consumer)
            VALUES ({A},{S1},{id_(61)},{id_(51)},'fixture'),
                   ({A},{S2},{id_(61)},{id_(51)},'fixture');
        INSERT INTO pos.audit_events (tenant_id,store_id,id,actor_id,action,target_type,request_id)
            VALUES ({A},NULL,{id_(62)},{MEMBER},'tenant fixture','tenant',{id_(63)}),
                   ({A},{S1},{id_(63)},{MEMBER},'store fixture','store',{id_(64)});
    """)


def check_scopes(db):
    value(db, "SELECT count(*) FROM pos.tickets;", 0, APP)
    value(db, "SELECT count(*) FROM pos.tickets;", 0, MIGRATOR)
    sql(db, "SELECT * FROM pos.tickets;", WORKER, error="42501")
    sql(db, "SELECT * FROM pos.owner_credentials;", APP, error="42501")
    sql(db, "SELECT * FROM pos.employee_credentials;", APP, error="42501")
    sql(db, "SELECT * FROM pos.users;", APP, error="42501")
    assert scoped(db, "SELECT name FROM pos.tickets") == "A1 ticket"
    assert scoped(db, "SELECT name FROM pos.categories") == "A catalog"
    sql(db, f"UPDATE pos.users SET status='DISABLED' WHERE id={USER1}")
    assert scoped(db, "SELECT count(*) FROM pos.tickets") == "0"
    assert scoped(db, "SELECT count(*) FROM pos.store_event_stream", WORKER) == "0"
    sql(db, f"UPDATE pos.users SET status='ACTIVE' WHERE id={USER1}")
    assert scoped(db, "SELECT count(*) FROM pos.tickets") == "1"
    value(db, "SELECT has_column_privilege('pos_scope_reader','pos.users','status','SELECT');", "t")
    value(db, "SELECT has_column_privilege('pos_scope_reader','pos.users','normalized_email','SELECT');", "f")
    sql(db, "SELECT * FROM pos.users;", APP, error="42501")
    assert scoped(db, f"SELECT count(*) FROM pos.tickets WHERE tenant_id={B} OR store_id={S2}") == "0"
    for condition in (f"tenant_id={B}", f"store_id={S2}"):
        assert scoped(db, f"UPDATE pos.tickets SET name='forbidden' WHERE {condition} RETURNING id") == ""
        assert scoped(db, f"DELETE FROM pos.tickets WHERE {condition} RETURNING id") == ""
    assert scoped(db, "SELECT count(*) FROM pos.store_event_stream", WORKER) == "1"
    value(db, "SELECT count(*) FROM pos.store_event_stream;", 0, WORKER)
    assert scoped(db, f"UPDATE pos.outbox_events SET attempts=1 WHERE store_id={S1} RETURNING attempts", WORKER) == "1"
    assert scoped(db, f"UPDATE pos.outbox_events SET attempts=1 WHERE store_id={S2} RETURNING attempts", WORKER) == ""
    assert scoped(db, "SELECT action FROM pos.audit_events") == "store fixture"
    for context in (
        TX.replace(f"app.store_id = {S1}", f"app.store_id = {S2}"),
        TX.replace(f"app.store_id = {S1}", "app.store_id = 'malformed'"),
        TX.replace(f"app.tenant_id = {A}", "app.tenant_id = 'malformed'"),
        TX.replace(f"app.membership_id = {MEMBER}", f"app.membership_id = {id_(60)}"),
        TX.replace(f"app.user_id = {USER1}", f"app.user_id = {USER2}"),
    ):
        assert scoped(db, "SELECT count(*) FROM pos.tickets", context=context) == "0"
    staff_tenant = TX.replace(f"SET LOCAL app.store_id = {S1};", "").replace(
        f"app.membership_id = {MEMBER}", f"app.membership_id = {STAFF}"
    ).replace(f"app.user_id = {USER1}", f"app.user_id = {STAFF}")
    assert scoped(db, "SELECT count(*) FROM pos.categories", context=staff_tenant) == "0"
    owner_tenant = TX.replace(f"SET LOCAL app.store_id = {S1};", "")
    assert scoped(db, "SELECT name FROM pos.categories", context=owner_tenant) == "A catalog"
    assert scoped(db, "SELECT count(*) FROM pos.tickets", context=owner_tenant) == "0"
    assert scoped(db, "SELECT action FROM pos.audit_events", context=owner_tenant) == "tenant fixture"
    # Same connection and login throughout. Commit and rollback must both erase local scope.
    value(db, TX + "SELECT count(*) FROM pos.tickets; COMMIT; SELECT count(*) FROM pos.tickets;"
          + TX + "SELECT count(*) FROM pos.tickets; ROLLBACK; SELECT count(*) FROM pos.tickets;",
          "1\n0\n1\n0", APP)
    for tenant, store in ((B, S1), (A, S2)):
        scoped(db, f"""INSERT INTO pos.tickets (tenant_id,store_id,id,name,normalized_name,opened_by)
           VALUES ({tenant},{store},{id_(23)},'Wrong','wrong',{MEMBER})""", error="42501")
    scoped(db, f"UPDATE pos.tickets SET store_id={S2} WHERE id={id_(21)}", error="42501")
    scoped(db, f"INSERT INTO pos.store_memberships VALUES ({A}, {S2}, {MEMBER})", error="42501")
    scoped(db, f"""INSERT INTO pos.tickets
       (tenant_id,store_id,id,name,normalized_name,status,opened_by,merged_into_id,closed_at)
       VALUES ({A},{S1},{id_(23)},'Wrong','wrong','MERGED',{MEMBER},{id_(22)},now())""", error="23503")
    scoped(db, f"""INSERT INTO pos.products (tenant_id,id,category_id,name,normalized_sku,base_price,version)
       VALUES ({A},{id_(24)},{id_(30)},'Wrong','wrong',1,1)""", error="23503")
    scoped(db, f"""INSERT INTO pos.products (tenant_id,id,category_id,name,normalized_sku,base_price)
       VALUES ({A},{id_(24)},{CATALOG},'Valid','sku',1)""")
    scoped(db, f"""INSERT INTO pos.products (tenant_id,id,category_id,name,normalized_sku,base_price)
       VALUES ({A},{id_(25)},{CATALOG},'Duplicate','sku',1)""", error="23505")
    for invalid in ("'DRAFT'", "'closed'"):
        scoped(db, f"""UPDATE pos.tickets SET status={invalid} WHERE id={id_(21)}""", error="23514")
    scoped(db, f"UPDATE pos.tickets SET version=0 WHERE id={id_(21)}", error="23514")
    scoped(db, f"DELETE FROM pos.categories WHERE id={CATALOG}", error="23503")


def financial_constraints(db):
    series, register, shift, checkout, payment, receipt, refund, station = map(id_, range(100, 108))
    sql(db, f"""
        INSERT INTO pos.receipt_series (tenant_id,store_id,id,document_type)
            VALUES ({A},{S1},{series},'RECEIPT');
        INSERT INTO pos.registers (tenant_id,store_id,id,name,receipt_series_id)
            VALUES ({A},{S1},{register},'Synthetic register',{series});
        INSERT INTO pos.shifts (tenant_id,store_id,id,register_id,opened_by,opening_cash)
            VALUES ({A},{S1},{shift},{register},{MEMBER},0);
        INSERT INTO pos.checkout_sessions
            (tenant_id,store_id,id,ticket_id,ticket_version,total_due,status,actor_id,expires_at,quote_snapshot)
            VALUES ({A},{S1},{checkout},{id_(21)},1,1,'ACTIVE',{MEMBER},now()+interval '2 minutes','{{}}');
        INSERT INTO pos.payments (tenant_id,store_id,id,ticket_id,checkout_id,shift_id,amount)
            VALUES ({A},{S1},{payment},{id_(21)},{checkout},{shift},1);
        INSERT INTO pos.receipts
            (tenant_id,store_id,id,payment_id,series_id,receipt_no,subtotal,discount,tax,total,business_date,snapshot)
            VALUES ({A},{S1},{receipt},{payment},{series},1,1,0,0,1,CURRENT_DATE,'{{}}');
        INSERT INTO pos.refunds (tenant_id,store_id,id,receipt_id,shift_id,amount,reason,approved_by)
            VALUES ({A},{S1},{refund},{receipt},{shift},1,'Synthetic',{MEMBER});
        INSERT INTO pos.stations (tenant_id,store_id,id,name,icon_key,target_seconds,kds_enabled,active)
            VALUES ({A},{S1},{station},'Kitchen','kitchen',1,true,true);
        INSERT INTO pos.station_members (tenant_id,store_id,station_id,membership_id)
            VALUES ({A},{S1},{station},{KITCHEN});
        INSERT INTO pos.employee_permissions (tenant_id,id,membership_id,permission_key,allowed)
            VALUES ({A},{id_(120)},{STAFF},'checkout',true);
        INSERT INTO pos.processed_commands (tenant_id,store_id,command_id,actor_id,action,request_hash,result)
            VALUES ({A},{S1},{id_(121)},{MEMBER},'synthetic',decode('00','hex'),'{{}}');
        INSERT INTO pos.order_rounds (tenant_id,store_id,id,origin_ticket_id,round_no,actor_id,command_id)
            VALUES ({A},{S1},{id_(122)},{id_(21)},1,{MEMBER},{id_(121)});
    """)
    duplicates = [
        f"""INSERT INTO pos.shifts (tenant_id,store_id,id,register_id,opened_by,opening_cash)
            VALUES ({A},{S1},{id_(130)},{register},{MEMBER},0)""",
        f"""INSERT INTO pos.checkout_sessions
            (tenant_id,store_id,id,ticket_id,ticket_version,total_due,status,actor_id,expires_at,quote_snapshot)
            VALUES ({A},{S1},{id_(131)},{id_(21)},1,1,'REVIEW',{MEMBER},now(),'{{}}')""",
        f"""INSERT INTO pos.payments (tenant_id,store_id,id,ticket_id,checkout_id,shift_id,amount)
            VALUES ({A},{S1},{id_(132)},{id_(21)},{checkout},{shift},1)""",
        f"""INSERT INTO pos.refunds (tenant_id,store_id,id,receipt_id,shift_id,amount,reason,approved_by)
            VALUES ({A},{S1},{id_(133)},{receipt},{shift},1,'Synthetic duplicate',{MEMBER})""",
        f"""INSERT INTO pos.employee_permissions (tenant_id,id,membership_id,permission_key,allowed)
            VALUES ({A},{id_(134)},{STAFF},'checkout',true)""",
        f"""INSERT INTO pos.processed_commands (tenant_id,store_id,command_id,actor_id,action,request_hash,result)
            VALUES ({A},{S2},{id_(121)},{MEMBER},'duplicate',decode('00','hex'),'{{}}')""",
        f"""INSERT INTO pos.store_event_stream
            (tenant_id,store_id,cursor,event_id,event_type,aggregate_id,aggregate_version,audience,payload)
            VALUES ({A},{S1},1,{id_(135)},'duplicate',{id_(21)},1,'{{}}','{{}}')""",
    ]
    for statement in duplicates:
        sql(db, statement + ";", error="23505")
    sql(db, f"""INSERT INTO pos.station_members (tenant_id,store_id,station_id,membership_id)
           VALUES ({A},{S1},{station},{STAFF});""", error="23503")
    scoped(db, f"""INSERT INTO pos.order_lines
        (tenant_id,store_id,id,round_id,product_id,product_name,sku_snapshot,quantity,unit_price,tax_snapshot,modifiers_snapshot)
        VALUES ({A},{S1},{id_(136)},{id_(122)},{id_(24)},'Synthetic','sku',0,1,'{{}}','[]')""", error="23514")
    scoped(db, "UPDATE pos.receipts SET total=2", error="42501")
    sql(db, "UPDATE pos.receipts SET total=2;", error="55000")
    sql(db, "DELETE FROM pos.refunds;", error="55000")
    sql(db, "UPDATE pos.store_event_stream SET aggregate_version=2;", error="55000")
    printer, route, job = map(id_, range(201, 204))
    scoped(db, f"""INSERT INTO pos.printers
        (tenant_id,store_id,id,name,transport,profile,paper_width_mm,capability,active)
        VALUES ({A},{S1},{printer},'Synthetic printer','TEST','TEST',80,'{{}}',true)""")
    scoped(db, f"""INSERT INTO pos.printer_routes
        (tenant_id,store_id,id,printer_id,document_type,active)
        VALUES ({A},{S1},{route},{printer},'RECEIPT',true)""")
    scoped(db, f"""INSERT INTO pos.print_jobs
        (tenant_id,store_id,id,route_id,printer_id,document_key,revision,payload)
        VALUES ({A},{S1},{job},{route},{printer},'NOT A SALE',1,'{{}}')""")
    scoped(db, f"DELETE FROM pos.print_jobs WHERE id={job}", error="42501")
    sql(db, f"DELETE FROM pos.print_jobs WHERE id={job};", error="55000")
    assert scoped(db, f"SELECT document_key FROM pos.print_jobs WHERE id={job}") == "NOT A SALE"
    assert scoped(db, f"UPDATE pos.print_jobs SET status='SENDING', lease_generation=1, lease_expires_at=now()+interval '1 minute' WHERE id={job} RETURNING status", WORKER) == "SENDING"



def check_migration_errors(db, baseline):
    with tempfile.TemporaryDirectory() as temp:
        source = Path(temp) / "migrations"
        shutil.copytree(baseline, source)
        first = sorted(source.glob("*.sql"))[0]
        contents = first.read_bytes()
        first.write_bytes(contents + b"-- synthetic checksum change\n")
        try:
            migrate(db, source)
        except AssertionError as error:
            assert "modified" in str(error) or "checksum" in str(error), error
        else:
            raise AssertionError("SQLx accepted a changed applied migration")
        finally:
            first.write_bytes(contents)

        (source / "202612270008_failure_probe.sql").write_text(
            "CREATE TABLE pos.migration_failure_probe (value integer); SELECT 1/0;\n"
        )
        try:
            migrate(db, source)
        except AssertionError as error:
            assert "division by zero" in str(error), error
        else:
            raise AssertionError("SQLx accepted an intentionally failing migration")
        value(db, "SELECT to_regclass('pos.migration_failure_probe') IS NULL;", "t")
        value(db, "SELECT count(*) FROM pos_migrations._sqlx_migrations;", 7)
        migrate(db, baseline)
    print("PASS modified checksum rejection and failed migration rollback")


def schema_dump(database):
    return run(pg_tool("pg_dump", "--schema-only", "--schema=pos", "--schema=pos_private", database))


def run_core01(baseline):
    assert HOST == "127.0.0.1", "CORE-01 requires a disposable loopback PostgreSQL cluster"
    value("postgres", "SHOW server_version_num;", 170012)
    prepare_roles()
    for db in (CLEAN, UPGRADE):
        migrate(db, baseline)
        before = sql(db, "SELECT version, encode(checksum, 'hex') FROM pos_migrations._sqlx_migrations ORDER BY version;")
        migrate(db, baseline)
        value(db, "SELECT version, encode(checksum, 'hex') FROM pos_migrations._sqlx_migrations ORDER BY version;", before)
        inventory(db)
    def comparable_ddl(db):
        return re.sub(r"^\\(?:un)?restrict .+$", "", schema_dump(db), flags=re.MULTILINE)

    assert comparable_ddl(CLEAN) == comparable_ddl(UPGRADE)
    value(UPGRADE, "SELECT id FROM public.fnd01_upgrade_marker;", 17)
    value(UPGRADE, "SELECT 1;", 1, "pos_health")
    sql(UPGRADE, "SELECT * FROM pos.tickets;", "pos_health", error="42501")
    print("PASS exact 69-table clean and FND-01 upgrade; SQLx migrations and repeat no-op; health preserved")
    check_migration_errors(CLEAN, baseline)
    seed(UPGRADE)
    check_scopes(UPGRADE)
    financial_constraints(UPGRADE)
    print("PASS direct-login roles, scope, pooled-connection reset, composite constraints and immutable history")

    archive = run(pg_tool("pg_dump", "-Fc", UPGRADE), text=False)
    run(
        pg_tool("pg_restore", "--exit-on-error", "--single-transaction", "-d", RESTORE),
        source=archive,
        text=False,
    )
    sql(RESTORE, (ROOT / "server/db/bootstrap-core-01.sql").read_text())
    inventory(RESTORE)
    value(RESTORE, "SELECT count(*) FROM pos.tickets;", 4)
    value(RESTORE, "SELECT count(*) FROM pos.receipts;", 1)
    value(RESTORE, "SELECT id FROM public.fnd01_upgrade_marker;", 17)
    assert scoped(RESTORE, "SELECT name FROM pos.tickets") == "A1 ticket"
    migrate(RESTORE, baseline)
    print("PASS synthetic dump/restore, scoped data and SQLx ledger")


if __name__ == "__main__":
    # Validate the immutable CORE-01 subset independently of later provisioning steps.
    with tempfile.TemporaryDirectory() as directory:
        baseline = Path(directory)
        migrations = sorted((ROOT / "server/migrations").glob("*.sql"))
        core01 = [path for path in migrations if int(path.name.split("_", 1)[0]) <= 202612270007]
        assert len(core01) == 7
        for path in core01:
            shutil.copy2(path, baseline / path.name)
        run_core01(baseline)
