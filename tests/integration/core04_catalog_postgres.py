"""Exercise the sales catalog with real scoped roles on disposable PostgreSQL."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

import core01_postgres as core
from core02_enrollment_postgres import dsn
from staging_process_readiness import run_staging_process, run_worker_process


def setup_catalog(db, offset, email):
    (tenant, foreign, first, second, outside, seller_user, seller, kitchen_user, kitchen,
     owner_user, owner, station_a, station_b, foreign_station, category, archived_category, tax,
     wings, sold_out, counter, archived, foreign_product, modifier_group, modifier, hidden_modifier,
     other_modifier, ticket, command, round_id, line, foreign_category) = map(
        core.id_, range(offset, offset + 31)
    )
    core.sql(db, f"""
        INSERT INTO pos.tenants (id,name,status) VALUES
          ({tenant},'Synthetic restaurant','ACTIVE'),({foreign},'Another restaurant','ACTIVE');
        INSERT INTO pos.stores (tenant_id,id,name,timezone,day_cutoff,status) VALUES
          ({tenant},{first},'First branch','Asia/Vientiane','00:00','ACTIVE'),
          ({tenant},{second},'Second branch','Asia/Vientiane','00:00','ACTIVE'),
          ({foreign},{outside},'Foreign branch','Asia/Vientiane','00:00','ACTIVE');
        INSERT INTO pos.users (id,normalized_email,status) VALUES
          ({seller_user},NULL,'ACTIVE'),({kitchen_user},NULL,'ACTIVE'),
          ({owner_user},'{email}','ACTIVE');
        INSERT INTO pos.owner_credentials (user_id) VALUES ({owner_user});
        INSERT INTO pos_private.verified_owner_emails (user_id,delivery_email)
          VALUES ({owner_user},'{email}');
        INSERT INTO pos.memberships (tenant_id,id,user_id,role,display_name,status) VALUES
          ({tenant},{seller},{seller_user},'STAFF','Synthetic Staff','ACTIVE'),
          ({tenant},{kitchen},{kitchen_user},'KITCHEN','Synthetic Kitchen','ACTIVE'),
          ({tenant},{owner},{owner_user},'OWNER','Synthetic Owner','ACTIVE');
        INSERT INTO pos.store_memberships (tenant_id,store_id,membership_id) VALUES
          ({tenant},{first},{seller}),({tenant},{second},{seller}),
          ({tenant},{first},{kitchen}),({tenant},{first},{owner}),({tenant},{second},{owner});
        INSERT INTO pos.stations (tenant_id,store_id,id,name,icon_key,target_seconds,kds_enabled,active) VALUES
          ({tenant},{first},{station_a},'Kitchen','kitchen',480,true,true),
          ({tenant},{second},{station_b},'Bar','bar',240,true,true),
          ({foreign},{outside},{foreign_station},'Other kitchen','kitchen',300,true,true);
        INSERT INTO pos.categories (tenant_id,id,name,sort_order,archived_at) VALUES
          ({tenant},{category},'ອາຫານ',0,NULL),
          ({tenant},{archived_category},'Archived category',1,now()),
          ({foreign},{foreign_category},'Foreign category',0,NULL);
        INSERT INTO pos.tax_profiles (tenant_id,id,name,rate_bps,inclusive,rounding_policy)
          VALUES ({tenant},{tax},'Synthetic tax',700,false,'synthetic_half_up');
        INSERT INTO pos.products (tenant_id,id,category_id,name,normalized_sku,base_price,tax_profile_id) VALUES
          ({tenant},{wings},{category},'ປີກໄກ່','wings',30000,{tax}),
          ({tenant},{sold_out},{category},'Juice','juice',20000,NULL),
          ({tenant},{counter},{category},'Counter item','counter',10000,NULL),
          ({tenant},{archived},{archived_category},'Archived sale item','archived',1000,NULL),
          ({foreign},{foreign_product},{foreign_category},'Foreign item','outside',900000,NULL);
        INSERT INTO pos.store_products (tenant_id,store_id,product_id,price_override,availability) VALUES
          ({tenant},{first},{wings},35000,true),({tenant},{first},{sold_out},NULL,false);
        INSERT INTO pos.category_station_routes (tenant_id,store_id,category_id,station_id,production_required) VALUES
          ({tenant},{first},{category},{station_a},true),({tenant},{second},{category},{station_b},true);
        INSERT INTO pos.product_station_routes (tenant_id,store_id,product_id,production_required)
          VALUES ({tenant},{first},{counter},false);
        INSERT INTO pos.modifier_groups (tenant_id,id,name,min_select,max_select)
          VALUES ({tenant},{modifier_group},'Serving options',1,1);
        INSERT INTO pos.modifier_options (tenant_id,id,group_id,name,price_delta,active,sort_order) VALUES
          ({tenant},{modifier},{modifier_group},'Extra',2000,true,0),
          ({tenant},{hidden_modifier},{modifier_group},'Inactive',5000,false,1),
          ({tenant},{other_modifier},{modifier_group},'Small',-1000,true,2);
        INSERT INTO pos.product_modifier_groups (tenant_id,product_id,group_id)
          VALUES ({tenant},{wings},{modifier_group});
        INSERT INTO pos.tickets (tenant_id,store_id,id,name,normalized_name,opened_by)
          VALUES ({tenant},{first},{ticket},'Historical ticket','historical ticket',{seller});
        INSERT INTO pos.processed_commands (tenant_id,store_id,actor_id,command_id,action,request_hash,result)
          VALUES ({tenant},{first},{seller},{command},'synthetic.catalog.fixture',sha256('catalog fixture'::bytea),'{{}}');
        INSERT INTO pos.order_rounds (tenant_id,store_id,id,origin_ticket_id,round_no,actor_id,command_id)
          VALUES ({tenant},{first},{round_id},{ticket},1,{seller},{command});
        INSERT INTO pos.order_lines (tenant_id,store_id,id,round_id,product_id,product_name,sku_snapshot,
            quantity,unit_price,station_id,tax_snapshot,modifiers_snapshot)
          VALUES ({tenant},{first},{line},{round_id},{wings},'ປີກໄກ່','wings',1,37000,{station_a},
                  '{{"version":1,"rate_bps":700,"inclusive":false}}','[{{"price_delta_lak":2000}}]');
    """)


def verify_catalog_amount_bounds(migrations):
    db = core.CLEAN
    tenant, first, wings, option = map(core.id_, (801, 803, 818, 824))
    unsafe_price = 9007199254740992
    product_filter = f"WHERE (tenant_id,id) = ({tenant},{wings})"
    core.sql(db, f"UPDATE pos.products SET base_price = {unsafe_price} {product_filter};")
    try:
        core.migrate(db, migrations)
    except AssertionError as error:
        assert "products_catalog_price_safe" in str(error), error
    else:
        raise AssertionError("The catalog bounds migration accepted an unsafe retained price")
    core.value(db, f"SELECT base_price FROM pos.products {product_filter};", unsafe_price)
    core.value(db, """
        SELECT count(*) FROM pos_migrations._sqlx_migrations WHERE version = 202612270022;
    """, 0)
    core.sql(db, f"UPDATE pos.products SET base_price = 30000 {product_filter};")
    core.migrate(db, migrations)
    for statement in (
        f"UPDATE pos.products SET base_price = {unsafe_price} {product_filter};",
        f"""UPDATE pos.store_products SET price_override = {unsafe_price}
            WHERE (tenant_id,store_id,product_id) = ({tenant},{first},{wings});""",
        f"""UPDATE pos.modifier_options SET price_delta = {-unsafe_price}
            WHERE (tenant_id,id) = ({tenant},{option});""",
    ):
        core.sql(db, statement, error="23514")
    print("PASS retained unsafe catalog price blocks migration without altering data and all catalog money columns reject unsafe values", flush=True)


def verify_product_scope_equivalence(db, unchanged_write_check):
    # Compare actual scoped runtime read results with the original verified
    # predicate on the same disposable rows and normal fixture role contexts.
    # This does not grant access, change a role, or use any real data.
    core.value(db, """SELECT with_check FROM pg_policies
        WHERE schemaname='pos' AND tablename='products' AND policyname='scoped_access';""",
        unchanged_write_check)
    aggregate = """SELECT coalesce(string_agg(tenant_id::text||':'||id::text,
        ',' ORDER BY tenant_id,id),'') FROM pos.products"""

    # A normal retained inactive Staff fixture has a store assignment but
    # no current authority. Preserve it as synthetic data for this regression.
    inactive_user, inactive_member = map(core.id_, (679, 680))
    core.sql(db, f"""INSERT INTO pos.users(id,status) VALUES({inactive_user},'ACTIVE');
        INSERT INTO pos.memberships(tenant_id,id,user_id,role,display_name,status)
          VALUES({core.id_(601)},{inactive_member},{inactive_user},'STAFF','QA inactive','INACTIVE');
        INSERT INTO pos.store_memberships(tenant_id,store_id,membership_id)
          VALUES({core.id_(601)},{core.id_(603)},{inactive_member});""")
    def compare(context, expect_empty=False):
        original = core.scoped(db, aggregate +
            " WHERE pos_private.can_access(tenant_id,NULL::uuid,false)",
            user=core.ADMIN, context=context)
        actual = core.scoped(db, aggregate, user=core.APP, context=context)
        assert actual == original, "Current product policy differs from original scope predicate"
        if expect_empty:
            assert actual == "", "Inactive or absent context should not return products"
    compare("BEGIN;", expect_empty=True)
    for tenant, store, member, user in (
        (601, 603, 611, 610),  # Owner selected first store
        (601, 604, 611, 610),  # Owner selected second store
        (601, 603, 607, 606),  # Staff
        (601, 604, 607, 606),  # Staff's assigned second store
        (601, 603, 609, 608),  # Kitchen
        (601, None, 611, 610), # Owner before a branch is selected
        (601, None, 607, 606), # Staff before selection
        (601, 603, 680, 679),  # Inactive retained Staff assignment
    ):
        selected = core.id_(store) if store is not None else "''"
        context = (f"BEGIN; SET LOCAL app.tenant_id={core.id_(tenant)};"
                   f"SET LOCAL app.store_id={selected};"
                   f"SET LOCAL app.membership_id={core.id_(member)};"
                   f"SET LOCAL app.user_id={core.id_(user)};")
        compare(context, expect_empty=(member in (680,) or (store is None and member==607)))
    print("PASS current product read policy equals original verified scope "
          "predicate across normal synthetic role/store/absent/inactive contexts; write check unchanged",
          flush=True)


def verify_current_schema_restore(source, restored, migrations, media_audit, media_history):
    # All contents are synthetic. Keep the logical dump only in memory in
    # this dedicated cluster and restore into the separately created empty DB.
    ledger = ("SELECT version,encode(checksum,'hex') "
              "FROM pos_migrations._sqlx_migrations ORDER BY version;")
    counts = """SELECT jsonb_build_object(
        'tenants',(SELECT count(*) FROM pos.tenants),
        'stores',(SELECT count(*) FROM pos.stores),
        'products',(SELECT count(*) FROM pos.products),
        'commands',(SELECT count(*) FROM pos.processed_commands),
        'order_lines',(SELECT count(*) FROM pos.order_lines),
        'audits',(SELECT count(*) FROM pos.audit_events),
        'events',(SELECT count(*) FROM pos.store_event_stream),
        'outbox',(SELECT count(*) FROM pos.outbox_events),
        'receipts',(SELECT count(*) FROM pos.receipts));"""
    original_ledger = core.sql(source, ledger)
    original_counts = core.sql(source, counts)
    original_media = core.sql(source, media_audit)
    original_history = core.sql(source, media_history)
    started = time.monotonic()
    # Match the existing fixture's explicit loopback connection parameters;
    # never allow the CLI to fall back to a system Unix socket.
    assert core.HOST == "127.0.0.1"
    fixture_env = dict(os.environ, PGHOST=core.HOST, PGPORT=core.PORT, PGUSER=core.ADMIN)
    archive = core.run(core.pg_tool("pg_dump", "--no-password", "-Fc", source),
                       env=fixture_env, text=False)
    assert archive.startswith(b"PGDMP"), "Expected PostgreSQL logical dump"
    core.run(core.pg_tool("pg_restore", "--no-password", "--exit-on-error",
                          "--single-transaction", "-d", restored),
             source=archive, env=fixture_env, text=False)
    # Role groups already exist in this same synthetic cluster. Database
    # connection and search-path configuration are restored explicitly using
    # the versioned provisioning scripts; schema objects and data are from dump.
    for adapter in ("core-01", "owner-enrollment", "device-auth", "owner-auth"):
        core.sql(restored, (core.ROOT / f"server/db/bootstrap-{adapter}.sql").read_text())
    core.sql(restored, f"GRANT CONNECT ON DATABASE {restored} TO pos_health;")
    core.value(restored, ledger, original_ledger)
    core.migrate(restored, migrations)
    core.value(restored, ledger, original_ledger)
    core.value(restored, counts, original_counts)
    core.value(restored, media_audit, original_media)
    core.value(restored, media_history, original_history)
    core.value(restored, "SELECT id FROM public.fnd01_upgrade_marker;", 17)
    # Preserve source data; the later normal worker smoke is the only
    # deliberate change to source outbox state.
    core.value(source, counts, original_counts)
    print(f"PASS full current synthetic database dump/restore, migration no-op, "
          f"record counts and media readiness ({time.monotonic()-started:.1f}s local)",
          flush=True)


def main():
    assert core.HOST == "127.0.0.1", "Use a disposable loopback PostgreSQL cluster"
    core.value("postgres", "SHOW server_version_num;", 170012)
    core.prepare_roles()
    for adapter in ("owner-enrollment", "device-auth", "owner-auth"):
        bootstrap = (core.ROOT / f"server/db/bootstrap-{adapter}.sql").read_text()
        for db in (core.UPGRADE, core.CLEAN):
            core.sql(db, bootstrap)
    migrations = core.ROOT / "server/migrations"
    with tempfile.TemporaryDirectory(prefix="core04-retained-") as old:
        for migration in sorted(migrations.glob("*.sql"))[:19]:
            shutil.copyfile(migration, Path(old) / migration.name)
        core.migrate(core.UPGRADE, Path(old))
        setup_catalog(core.UPGRADE, 601, "catalog-read@example.test")
        core.migrate(core.CLEAN, Path(old))
        setup_catalog(core.CLEAN, 801, "catalog-amounts@example.test")
    original_product_write_check=core.sql(core.UPGRADE,"""SELECT with_check FROM pg_policies
        WHERE schemaname='pos' AND tablename='products' AND policyname='scoped_access';""")
    # Retained legacy configuration is intentionally incompatible. It remains
    # visible after migration, and new invalid writes fail until repaired explicitly.
    legacy_tenant, legacy_id = core.id_(801), core.id_(890)
    core.sql(core.CLEAN, f"""INSERT INTO pos.tax_profiles
        (tenant_id,id,name,rate_bps,inclusive,rounding_policy)
        VALUES ({legacy_tenant},{legacy_id},'Retained invalid QA',10001,false,'unknown_policy');""")
    # Two retained pre-media reference examples: one legacy external label
    # and one canonical-looking reference without a durable upload receipt.
    # Neither is real media and the migration must preserve both for review.
    retained_media_product, retained_canonical_product = map(core.id_, (818,819))
    retained_asset = core.id_(898).strip("'")
    tenant_text = legacy_tenant.strip("'")
    product_text = retained_canonical_product.strip("'")
    retained_canonical_key = (f"tenants/{tenant_text}/products/{product_text}/"
                              f"assets/{retained_asset}/thumbnail.jpg")
    core.sql(core.CLEAN,f"""UPDATE pos.products SET image_key='qa-retained-legacy'
        WHERE (tenant_id,id)=({legacy_tenant},{retained_media_product});
        UPDATE pos.products SET image_key='{retained_canonical_key}'
        WHERE (tenant_id,id)=({legacy_tenant},{retained_canonical_product});""")
    # Retained explicit baseline-disabled/limits and unknown keys must survive
    # the seed backfill; absent defaults are initialized without a paid tier.
    core.sql(core.CLEAN, f"""INSERT INTO pos.tenant_modules(tenant_id,module_key,enabled,limits)
        VALUES ({legacy_tenant},'CATALOG',false,'{{"review_required":true}}'),
               ({legacy_tenant},'qa-legacy',false,'{{}}');""")
    verify_catalog_amount_bounds(migrations)
    core.value(core.CLEAN, f"""SELECT rate_bps || ':' || rounding_policy FROM pos.tax_profiles
        WHERE (tenant_id,id)=({legacy_tenant},{legacy_id});""", "10001:unknown_policy")
    core.value(core.CLEAN, """SELECT convalidated FROM pg_constraint
        WHERE conname='tax_profiles_fin01_policy' AND conrelid='pos.tax_profiles'::regclass;""", "f")
    for rate, policy in ((-1, "half_up"), (10001, "half_up"), (700, "unknown_policy")):
        core.sql(core.CLEAN, f"""INSERT INTO pos.tax_profiles
            (tenant_id,id,name,rate_bps,inclusive,rounding_policy)
            VALUES ({legacy_tenant},gen_random_uuid(),'Rejected QA',{rate},false,'{policy}');""", error="23514")
    core.sql(core.CLEAN, f"""UPDATE pos.tax_profiles SET rate_bps=700,rounding_policy='group_half_up',version=version+1
        WHERE (tenant_id,id)=({legacy_tenant},{legacy_id});
        ALTER TABLE pos.tax_profiles VALIDATE CONSTRAINT tax_profiles_fin01_policy;""")
    core.value(core.CLEAN, """SELECT convalidated FROM pg_constraint
        WHERE conname='tax_profiles_fin01_policy' AND conrelid='pos.tax_profiles'::regclass;""", "t")
    print("PASS retained invalid tax profile preserved, new invalid writes blocked, explicit repair validates FIN-01 constraint", flush=True)
    audit = (core.ROOT / "server/db/audit-fin01-tax-policy.sql").read_text()
    core.value(core.CLEAN, audit, "t\n0\n1")
    # A direct runtime connection cannot certify a database-wide release gate.
    # The same retained fixture must fail rather than appear falsely clean.
    core.sql(core.CLEAN, audit, user=core.APP, error="42501")
    # Also check the audit script itself forces psql to stop on error even if
    # invoked without the recommended command-line setting.
    core.run(
        core.pg_tool("psql", "-X", "--no-password", "-Atq", "--set=ON_ERROR_STOP=0", core.CLEAN),
        source="\\set VERBOSITY verbose\n" + audit,
        env=dict(os.environ, PGHOST=core.HOST, PGPORT=core.PORT,
                 PGUSER=core.APP, PGPASSWORD=core.PASSWORD),
        error="42501",
    )
    core.value(core.CLEAN, audit, "t\n0\n1")
    print("PASS release audit fails closed for direct restricted login, including caller without ON_ERROR_STOP", flush=True)
    print("PASS read-only tax readiness audit flags retained incomplete historical tax snapshot without modifying it", flush=True)
    core.migrate(core.UPGRADE, migrations)
    verify_product_scope_equivalence(core.UPGRADE, original_product_write_check)

    core.value(core.CLEAN, f"""SELECT enabled::text || ':' || limits::text FROM pos.tenant_modules
        WHERE tenant_id={legacy_tenant} AND module_key='CATALOG';""", 'false:{"review_required": true}')
    core.value(core.CLEAN, f"""SELECT count(*) FROM pos.tenant_modules WHERE tenant_id={legacy_tenant};""", 10)
    core.value(core.CLEAN, """SELECT count(*) FROM pg_policies WHERE policyname LIKE 'v1_module_backfill_%';""", 0)
    core.value(core.CLEAN, "SELECT has_table_privilege('pos_runtime','pos.tenant_modules','INSERT');", "f")
    core.value(core.CLEAN, "SELECT has_table_privilege('pos_owner_auth','pos.tenant_modules','INSERT');", "f")
    print("PASS V1 baseline seed preserved explicit legacy rows, removed temporary policy and no runtime write",flush=True)
    media_audit=(core.ROOT / "server/db/audit-product-media-readiness.sql").read_text()
    core.value(core.CLEAN,media_audit,"2|1|1")
    core.value(core.CLEAN,f"SELECT image_key FROM pos.products WHERE (tenant_id,id)=({legacy_tenant},{retained_media_product});","qa-retained-legacy")
    core.value(core.CLEAN,f"SELECT image_key FROM pos.products WHERE (tenant_id,id)=({legacy_tenant},{retained_canonical_product});",retained_canonical_key)
    print("PASS read-only database media readiness flags retained references without modifying them",flush=True)
    media_history=(core.ROOT / "server/db/audit-product-media-history.sql").read_text()
    # Retained synthetic data-quality cases; malformed receipts must be counted
    # for review without casts failing or classifying them as valid history.
    bad_receipt, ahead_receipt, same_version_receipt = map(core.id_, (899, 900, 901))
    core.sql(core.CLEAN, f"""INSERT INTO pos.processed_commands
        (tenant_id,store_id,actor_id,command_id,action,request_hash,result)
        VALUES ({legacy_tenant},{core.id_(803)},{core.id_(807)},{bad_receipt},'catalog.product_image_saved',
                sha256('malformed synthetic media receipt'::bytea),
                '{{"id":"not-a-uuid","image_key":"synthetic","version":"2"}}'),
               ({legacy_tenant},{core.id_(803)},{core.id_(807)},{ahead_receipt},'catalog.product_image_saved',
                sha256('ahead synthetic media receipt'::bytea),
                jsonb_build_object('id',{retained_canonical_product}::uuid,'version',999999,
                   'image_key',format('tenants/%s/products/%s/assets/%s/thumbnail.jpg',
                   {legacy_tenant}::uuid,{retained_canonical_product}::uuid,{ahead_receipt}::uuid))),
               ({legacy_tenant},{core.id_(803)},{core.id_(807)},{same_version_receipt},'catalog.product_image_saved',
                sha256('same-version mismatch synthetic media receipt'::bytea),
                jsonb_build_object('id',{retained_canonical_product}::uuid,
                   'version',(SELECT version FROM pos.products WHERE (tenant_id,id)=({legacy_tenant},{retained_canonical_product})),
                   'image_key',format('tenants/%s/products/%s/assets/%s/thumbnail.jpg',
                   {legacy_tenant}::uuid,{retained_canonical_product}::uuid,{same_version_receipt}::uuid)));""")
    core.value(core.CLEAN,media_history,"3|0|0|3")
    core.value(core.CLEAN,media_audit,"2|1|1")
    print("PASS media receipt history counts malformed and inconsistent retained receipts without modifying current references",flush=True)

    core.value(core.UPGRADE, "SELECT id FROM public.fnd01_upgrade_marker;", 17)
    core.value(core.UPGRADE, f"""
        SELECT catalog_version || ':' || routing_version
        FROM pos.stores WHERE (tenant_id,id) = ({core.id_(601)},{core.id_(603)});
    """, "1:1")
    core.value(core.UPGRADE, f"""
        SELECT production_required OR inherit_category FROM pos.product_station_routes
        WHERE (tenant_id,store_id,product_id) = ({core.id_(601)},{core.id_(603)},{core.id_(620)});
    """, "f")
    core.value(core.UPGRADE, f"""
        SELECT unit_price FROM pos.order_lines WHERE (tenant_id,id) = ({core.id_(601)},{core.id_(630)});
    """, 37000)
    print("PASS migration from 019 with retained branch pricing, explicit no-production routing and order line", flush=True)
    setup_catalog(core.UPGRADE, 701, "catalog-owner@example.test")
    # Direct SQL fixture bypasses self-service provisioning after migrations.
    # Explicitly initialize its CATALOG baseline for prospective write tests.
    core.sql(core.UPGRADE, f"""INSERT INTO pos.tenant_modules(tenant_id,module_key,enabled,limits)
        VALUES ({core.id_(701)},'CATALOG',true,'{{}}');""")
    device_login = f"core04_device_{core.SUFFIX}"
    owner_login = f"core04_owner_{core.SUFFIX}"
    enrollment_login = f"core04_enrollment_{core.SUFFIX}"
    core.sql("postgres", f"""
        CREATE ROLE {device_login} LOGIN PASSWORD '{core.PASSWORD}';
        GRANT pos_device_auth TO {device_login} WITH INHERIT TRUE, SET FALSE;
        CREATE ROLE {owner_login} LOGIN PASSWORD '{core.PASSWORD}';
        GRANT pos_owner_auth TO {owner_login} WITH INHERIT TRUE, SET FALSE;
        CREATE ROLE {enrollment_login} LOGIN PASSWORD '{core.PASSWORD}';
        GRANT pos_owner_enrollment TO {enrollment_login} WITH INHERIT TRUE, SET FALSE;
    """)
    env = dict(
        os.environ,
        CORE04_ADMIN_DSN=dsn(core.ADMIN, os.environ["PGPASSWORD"], core.UPGRADE),
        CORE04_RUNTIME_DSN=dsn(core.APP, core.PASSWORD, core.UPGRADE),
        CORE04_DEVICE_DSN=dsn(device_login, core.PASSWORD, core.UPGRADE),
        CORE04_OWNER_DSN=dsn(owner_login, core.PASSWORD, core.UPGRADE),
    )
    test_command = [
        "cargo", "test", "--manifest-path", str(core.ROOT / "server/Cargo.toml"),
        "--locked", "-p", "pos-api", "--test", "core04_catalog", "--", "--ignored",
    ]
    benchmark_enabled = os.environ.get("POS_QA_PRODUCT_FILTER_BENCHMARK") == "1"
    if benchmark_enabled:
        # The Rust harness captures successful test stdout by default.
        # Expose the explicit benchmark measurements only in the opted-in run.
        test_command.append("--show-output")
    subprocess.run(test_command, env=env, check=True,
                   timeout=180 if benchmark_enabled else None)
    # Actual synthetic API upload wrote its canonical reference and durable
    # receipt. Reports contain aggregate counts only; no provider is contacted.
    core.value(core.UPGRADE,media_audit,"1|0|0")
    print("PASS read-only database media readiness verifies current API upload receipt",flush=True)
    core.value(core.UPGRADE,media_history,"2|1|1|0")
    print("PASS actual synthetic image replacement produces one current and one valid historical receipt",flush=True)
    verify_current_schema_restore(core.UPGRADE, core.RESTORE, migrations, media_audit, media_history)
    # Build and launch the real process, not the in-process Axum test router.
    subprocess.run(["cargo", "build", "--manifest-path", str(core.ROOT / "server/Cargo.toml"),
                    "--locked", "-p", "pos-api", "--bin", "pos-api",
                    "-p", "pos-worker", "--bin", "pos-worker"], check=True)
    target = Path(os.environ.get("CARGO_TARGET_DIR", core.ROOT / "server/target"))
    run_staging_process(
        (target / "debug/pos-api").resolve(),
        health_dsn=dsn("pos_health", "pos_health", core.UPGRADE),
        enrollment_dsn=dsn(enrollment_login, core.PASSWORD, core.UPGRADE),
        owner_dsn=env["CORE04_OWNER_DSN"],
        device_dsn=env["CORE04_DEVICE_DSN"],
        runtime_dsn=env["CORE04_RUNTIME_DSN"],
    )
    # Existing fixture first store (701/703) has committed notifications
    # after the Owner management tests. Start the real worker with its normal
    # configured-store mechanism and observe the pending count drain.
    tenant_id, store_id, owner_user_id, owner_id = map(core.id_, (701, 703, 710, 711))
    scope = {"tenant_id": tenant_id.strip("'"), "store_id": store_id.strip("'"),
             "membership_id": owner_id.strip("'"), "user_id": owner_user_id.strip("'")}
    def pending_count():
        return int(core.sql(core.UPGRADE, f"""SELECT count(*) FROM pos.outbox_events
            WHERE (tenant_id,store_id)=({tenant_id},{store_id})
            AND consumer='store_notifications' AND delivery_status='PENDING';"""))
    run_worker_process((target / "debug/pos-worker").resolve(),
                       worker_dsn=dsn(core.WORKER,core.PASSWORD,core.UPGRADE),
                       scope=scope,pending_count=pending_count)
    run_staging_process(
        (target / "debug/pos-api").resolve(),
        health_dsn=dsn("pos_health", "pos_health", core.RESTORE),
        enrollment_dsn=dsn(enrollment_login, core.PASSWORD, core.RESTORE),
        owner_dsn=dsn(owner_login, core.PASSWORD, core.RESTORE),
        device_dsn=dsn(device_login, core.PASSWORD, core.RESTORE),
        runtime_dsn=dsn(core.APP, core.PASSWORD, core.RESTORE),
    )
    def restored_pending_count():
        return int(core.sql(core.RESTORE, f"""SELECT count(*) FROM pos.outbox_events
            WHERE (tenant_id,store_id)=({tenant_id},{store_id})
            AND consumer='store_notifications' AND delivery_status='PENDING';"""))
    run_worker_process((target / "debug/pos-worker").resolve(),
                       worker_dsn=dsn(core.WORKER, core.PASSWORD, core.RESTORE),
                       scope=scope, pending_count=restored_pending_count)
    print("PASS restored full-schema database starts configured API and worker", flush=True)
    print("PASS CORE-04 scoped PostgreSQL catalog reads, versioned management writes and historical order snapshots")


if __name__ == "__main__":
    main()
