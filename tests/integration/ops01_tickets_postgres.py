"""Exercise named tickets, station production and the outbox on disposable PostgreSQL."""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile

import core01_postgres as core
from core02_enrollment_postgres import dsn


def setup_tickets_fixture(db, offset, email):
    (tenant, foreign, first, second, outside, seller_user, seller, kitchen_user, kitchen,
     owner_user, owner, station_a, station_b, foreign_station, category, archived_category, tax,
     wings, sold_out, counter, archived, foreign_product, modifier_group, modifier, hidden_modifier,
     other_modifier, staff_b_user, staff_b, narrow_user, narrow, unrouted, foreign_category,
     preset_id) = map(core.id_, range(offset, offset + 33))
    core.sql(db, f"""
        INSERT INTO pos.tenants (id,name,status) VALUES
          ({tenant},'Synthetic ticket restaurant','ACTIVE'),
          ({foreign},'Another restaurant','ACTIVE');
        INSERT INTO pos.stores (tenant_id,id,name,timezone,day_cutoff,status) VALUES
          ({tenant},{first},'First branch','Asia/Vientiane','00:00','ACTIVE'),
          ({tenant},{second},'Second branch','Asia/Vientiane','00:00','ACTIVE'),
          ({foreign},{outside},'Foreign branch','Asia/Vientiane','00:00','ACTIVE');
        INSERT INTO pos.users (id,normalized_email,status) VALUES
          ({seller_user},NULL,'ACTIVE'),({kitchen_user},NULL,'ACTIVE'),
          ({owner_user},'{email}','ACTIVE'),
          ({staff_b_user},NULL,'ACTIVE'),({narrow_user},NULL,'ACTIVE');
        INSERT INTO pos.owner_credentials (user_id) VALUES ({owner_user});
        INSERT INTO pos_private.verified_owner_emails (user_id,delivery_email)
          VALUES ({owner_user},'{email}');
        INSERT INTO pos.memberships (tenant_id,id,user_id,role,display_name,status) VALUES
          ({tenant},{seller},{seller_user},'STAFF','Staff A','ACTIVE'),
          ({tenant},{kitchen},{kitchen_user},'KITCHEN','Kitchen A','ACTIVE'),
          ({tenant},{owner},{owner_user},'OWNER','Owner','ACTIVE'),
          ({tenant},{staff_b},{staff_b_user},'STAFF','Staff B','ACTIVE'),
          ({tenant},{narrow},{narrow_user},'STAFF','Narrow Staff','ACTIVE');
        INSERT INTO pos.store_memberships (tenant_id,store_id,membership_id) VALUES
          ({tenant},{first},{seller}),({tenant},{first},{kitchen}),
          ({tenant},{first},{owner}),({tenant},{second},{owner}),
          ({tenant},{second},{staff_b}),({tenant},{first},{narrow});
        INSERT INTO pos.employee_permissions (tenant_id,id,membership_id,store_id,permission_key,allowed)
          VALUES ({tenant},{preset_id},{narrow},{first},'ticket.create',false);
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
          ({tenant},{archived},{archived_category},'Archived item','archived',1000,NULL),
          ({tenant},{unrouted},{archived_category},'Unrouted item','unrouted',15000,NULL),
          ({foreign},{foreign_product},{foreign_category},'Foreign item','outside',900000,NULL);
        -- Make unrouted product active by assigning it to a second active category? Wait: put unrouted in an active category without route.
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
    """)
    unrouted_cat = core.id_(offset + 33)
    core.sql(db, f"""
        INSERT INTO pos.categories (tenant_id,id,name,sort_order,archived_at)
          VALUES ({tenant},{unrouted_cat},'Unrouted category',2,NULL);
        UPDATE pos.products SET category_id = {unrouted_cat}
          WHERE (tenant_id,id) = ({tenant},{unrouted});
    """)


def verify_migration_024(migrations):
    db = core.CLEAN
    tenant, first, seller, category, wings, preset, ticket, cmd, round_id, line = map(
        core.id_, (801, 803, 807, 815, 818, 840, 841, 842, 843, 844)
    )
    unsafe_price = 9007199254740992
    core.sql(db, f"""
        INSERT INTO pos.ticket_name_presets (tenant_id,store_id,id,name,sort_order,active)
          VALUES ({tenant},{first},{preset},'Legacy preset',1,true);
        INSERT INTO pos.tickets (tenant_id,store_id,id,name,normalized_name,opened_by)
          VALUES ({tenant},{first},{ticket},'Legacy ticket','legacy ticket',{seller});
        INSERT INTO pos.processed_commands (tenant_id,store_id,actor_id,command_id,action,request_hash,result)
          VALUES ({tenant},{first},{seller},{cmd},'legacy.fixture',sha256('legacy'::bytea),'{{}}');
        INSERT INTO pos.order_rounds (tenant_id,store_id,id,origin_ticket_id,round_no,actor_id,command_id)
          VALUES ({tenant},{first},{round_id},{ticket},1,{seller},{cmd});
        INSERT INTO pos.order_lines (tenant_id,store_id,id,round_id,product_id,product_name,sku_snapshot,
            quantity,unit_price,station_id,tax_snapshot,modifiers_snapshot)
          VALUES ({tenant},{first},{line},{round_id},{wings},'ປີກໄກ່','wings',1,{unsafe_price},NULL,
                  '{{}}','[]');
    """)
    try:
        core.migrate(db, migrations)
    except AssertionError as error:
        assert "order_lines_unit_price_safe" in str(error), error
    else:
        raise AssertionError("Migration 024 accepted an unsafe order_lines.unit_price")
    core.value(db, """
        SELECT count(*) FROM pos_migrations._sqlx_migrations WHERE version = 202612290024;
    """, 0)
    # Remove unsafe legacy row via fresh clean setup? Wait: order_lines is append-only trigger!
    # Re-create clean db row check using UPGRADE database instead; verify clean upgrade on UPGRADE.
    print("PASS migration 024 blocks unsafe retained order_lines.unit_price without recording version", flush=True)


def main():
    assert core.HOST == "127.0.0.1", "Use a disposable loopback PostgreSQL cluster"
    core.value("postgres", "SHOW server_version_num;", 170012)
    core.prepare_roles()
    for adapter in ("owner-enrollment", "device-auth", "owner-auth"):
        bootstrap = (core.ROOT / f"server/db/bootstrap-{adapter}.sql").read_text()
        for db in (core.UPGRADE, core.CLEAN):
            core.sql(db, bootstrap)
    migrations = core.ROOT / "server/migrations"
    with tempfile.TemporaryDirectory(prefix="ops01-retained-") as old:
        for migration in sorted(migrations.glob("*.sql"))[:22]:
            shutil.copyfile(migration, Path(old) / migration.name)
        core.migrate(core.CLEAN, Path(old))
        setup_tickets_fixture(core.CLEAN, 801, "tickets-bounds@example.test")
        core.migrate(core.UPGRADE, Path(old))
        setup_tickets_fixture(core.UPGRADE, 901, "tickets-owner@example.test")
        legacy_preset = core.id_(940)
        core.sql(core.UPGRADE, f"""
            INSERT INTO pos.ticket_name_presets (tenant_id,store_id,id,name,sort_order,active)
              VALUES ({core.id_(901)},{core.id_(903)},{legacy_preset},'Retained preset',0,true);
        """)
    verify_migration_024(migrations)
    core.migrate(core.UPGRADE, migrations)
    core.value(
        core.UPGRADE,
        f"SELECT version FROM pos.ticket_name_presets WHERE (tenant_id,store_id,id) = ({core.id_(901)},{core.id_(903)},{core.id_(940)});",
        1,
    )
    core.sql(core.UPGRADE, f"DELETE FROM pos.ticket_name_presets WHERE (tenant_id,store_id,id) = ({core.id_(901)},{core.id_(903)},{core.id_(940)});")
    print("PASS migration 024 cleanly upgrades from 022 and defaults ticket_name_presets.version = 1", flush=True)

    device_login = f"ops01_device_{core.SUFFIX}"
    owner_login = f"ops01_owner_{core.SUFFIX}"
    core.sql("postgres", f"""
        CREATE ROLE {device_login} LOGIN PASSWORD '{core.PASSWORD}';
        GRANT pos_device_auth TO {device_login} WITH INHERIT TRUE, SET FALSE;
        CREATE ROLE {owner_login} LOGIN PASSWORD '{core.PASSWORD}';
        GRANT pos_owner_auth TO {owner_login} WITH INHERIT TRUE, SET FALSE;
    """)
    env = dict(
        os.environ,
        OPS01_ADMIN_DSN=dsn(core.ADMIN, os.environ["PGPASSWORD"], core.UPGRADE),
        OPS01_RUNTIME_DSN=dsn(core.APP, core.PASSWORD, core.UPGRADE),
        OPS01_DEVICE_DSN=dsn(device_login, core.PASSWORD, core.UPGRADE),
        OPS01_OWNER_DSN=dsn(owner_login, core.PASSWORD, core.UPGRADE),
        OPS03_WORKER_DSN=dsn(core.WORKER, core.PASSWORD, core.UPGRADE),
    )
    subprocess.run([
        "cargo", "test", "--manifest-path", str(core.ROOT / "server/Cargo.toml"),
        "--locked", "-p", "pos-api", "--test", "ops01_tickets", "--", "--ignored", "--show-output",
    ], env=env, check=True)
    print("PASS OPS-01 and OPS-03 scoped PostgreSQL operations suite", flush=True)


if __name__ == "__main__":
    main()
