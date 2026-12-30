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


def approval_fixture(db, first, email, *, reverse_job_order=False):
    (tenant, store, owner_user, owner, staff_user, staff, other_user, other, kitchen_user, kitchen,
     station, category, product, ticket, command, order_round, line, unit, job, other_store,
     waiting_line, waiting_unit, waiting_job, alternate_line) = map(
        core.id_, range(first, first + 24)
    )
    if reverse_job_order:
        job, waiting_job = waiting_job, job
    core.sql(db, f"""
        INSERT INTO pos.tenants (id,name,status) VALUES ({tenant},'Approval fixture','ACTIVE');
        INSERT INTO pos.stores (tenant_id,id,name,timezone,day_cutoff,status) VALUES
          ({tenant},{store},'Approval branch','Asia/Vientiane','00:00','ACTIVE'),
          ({tenant},{other_store},'Other branch','Asia/Vientiane','00:00','ACTIVE');
        INSERT INTO pos.users (id,normalized_email,status) VALUES
          ({owner_user},'{email}','ACTIVE'),
          ({staff_user},NULL,'ACTIVE'),({other_user},NULL,'ACTIVE'),({kitchen_user},NULL,'ACTIVE');
        INSERT INTO pos.owner_credentials (user_id) VALUES ({owner_user});
        INSERT INTO pos_private.verified_owner_emails (user_id,delivery_email)
          VALUES ({owner_user},'{email}');
        INSERT INTO pos.memberships (tenant_id,id,user_id,role,display_name,status) VALUES
          ({tenant},{owner},{owner_user},'OWNER','Synthetic Owner','ACTIVE'),
          ({tenant},{staff},{staff_user},'STAFF','Synthetic requester','ACTIVE'),
          ({tenant},{other},{other_user},'STAFF','Other staff','ACTIVE'),
          ({tenant},{kitchen},{kitchen_user},'KITCHEN','Synthetic KDS','ACTIVE');
        INSERT INTO pos.store_memberships (tenant_id,store_id,membership_id) VALUES
          ({tenant},{store},{owner}),({tenant},{other_store},{owner}),
          ({tenant},{store},{staff}),({tenant},{store},{other}),({tenant},{store},{kitchen});
        INSERT INTO pos.stations (tenant_id,store_id,id,name,icon_key,target_seconds,kds_enabled,active)
          VALUES ({tenant},{store},{station},'Kitchen','kitchen',600,true,true);
        INSERT INTO pos.categories (tenant_id,id,name,sort_order) VALUES ({tenant},{category},'Food',0);
        INSERT INTO pos.products (tenant_id,id,category_id,name,normalized_sku,base_price)
          VALUES ({tenant},{product},{category},'Synthetic soup','qa-soup',25000);
        INSERT INTO pos.tickets (tenant_id,store_id,id,name,normalized_name,opened_by)
          VALUES ({tenant},{store},{ticket},'QA ticket','qa ticket',{staff});
        INSERT INTO pos.processed_commands (tenant_id,store_id,actor_id,command_id,action,request_hash,result)
          VALUES ({tenant},{store},{staff},{command},'synthetic.fixture',sha256('fixture'::bytea),'{{}}');
        INSERT INTO pos.order_rounds (tenant_id,store_id,id,origin_ticket_id,round_no,actor_id,command_id)
          VALUES ({tenant},{store},{order_round},{ticket},1,{staff},{command});
        INSERT INTO pos.order_lines (tenant_id,store_id,id,round_id,product_id,product_name,sku_snapshot,
            quantity,unit_price,station_id,tax_snapshot,modifiers_snapshot)
          VALUES ({tenant},{store},{line},{order_round},{product},'Synthetic soup','qa-soup',1,25000,{station},'{{}}','[]'),
                 ({tenant},{store},{waiting_line},{order_round},{product},'Waiting soup','qa-soup',1,15000,{station},'{{}}','[]'),
                 ({tenant},{store},{alternate_line},{order_round},{product},'Other soup','qa-soup',1,20000,{station},'{{}}','[]');
        INSERT INTO pos.order_units (tenant_id,store_id,id,order_line_id,unit_no,current_ticket_id)
          VALUES ({tenant},{store},{unit},{line},1,{ticket}),
                 ({tenant},{store},{waiting_unit},{waiting_line},1,{ticket});
        INSERT INTO pos.production_jobs (tenant_id,store_id,id,order_unit_id,station_id,status,target_seconds,started_at)
          VALUES ({tenant},{store},{job},{unit},{station},'PREPARING',600,now());
        INSERT INTO pos.production_jobs (tenant_id,store_id,id,order_unit_id,station_id,target_seconds)
          VALUES ({tenant},{store},{waiting_job},{waiting_unit},{station},600);
    """)


def main():
    assert core.HOST == "127.0.0.1", "Use a disposable loopback PostgreSQL cluster"
    core.value("postgres", "SHOW server_version_num;", 170012)
    core.prepare_roles()
    for adapter in ("owner-enrollment", "device-auth", "owner-auth"):
        core.sql(core.UPGRADE, (core.ROOT / f"server/db/bootstrap-{adapter}.sql").read_text())
    core.migrate(core.UPGRADE, core.ROOT / "server/migrations")
    core.value(core.UPGRADE, "SELECT id FROM public.fnd01_upgrade_marker;", 17)
    owner_guard(core.UPGRADE)
    approval_fixture(core.UPGRADE, 401, "core03-owner@example.test")
    approval_fixture(core.UPGRADE, 501, "core03-concurrency-owner@example.test")
    approval_fixture(core.UPGRADE, 601, "ops03-lock-order-owner@example.test", reverse_job_order=True)
    device_login = f"core03_device_{core.SUFFIX}"
    owner_login = f"core03_owner_{core.SUFFIX}"
    core.sql("postgres", f"""
        CREATE ROLE {device_login} LOGIN PASSWORD '{core.PASSWORD}';
        GRANT pos_device_auth TO {device_login} WITH INHERIT TRUE, SET FALSE;
        CREATE ROLE {owner_login} LOGIN PASSWORD '{core.PASSWORD}';
        GRANT pos_owner_auth TO {owner_login} WITH INHERIT TRUE, SET FALSE;
    """)
    env = dict(
        os.environ,
        CORE03_ADMIN_DSN=dsn(core.ADMIN, os.environ["PGPASSWORD"], core.UPGRADE),
        CORE03_RUNTIME_DSN=dsn(core.APP, core.PASSWORD, core.UPGRADE),
        CORE03_DEVICE_DSN=dsn(device_login, core.PASSWORD, core.UPGRADE),
        CORE03_OWNER_DSN=dsn(owner_login, core.PASSWORD, core.UPGRADE),
    )
    print(core.run([
        "cargo", "test", "--manifest-path", str(core.ROOT / "server/Cargo.toml"),
        "--locked", "-p", "pos-api", "--test", "core03_authorization", "--", "--ignored", "--show-output",
    ], env=env))
    print("PASS real PostgreSQL staff grants, Kitchen station and printer scope, permission epochs, and exact approvals")


if __name__ == "__main__":
    main()
