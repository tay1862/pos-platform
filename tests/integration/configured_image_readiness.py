"""Configured image smoke using a dedicated empty loopback PG test cluster.

--native validates the exact synthetic fixture with local binaries. --images
runs previously built local-only images, for disposable Linux CI only.
"""
import argparse
import os
import sys
from pathlib import Path

import core01_postgres as core
from core02_enrollment_postgres import dsn
from staging_process_readiness import run_staging_process, run_worker_process


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group(required=True)
    modes.add_argument('--native', type=Path, help='directory of built native pos-api and pos-worker')
    modes.add_argument('--images', action='store_true')
    args = parser.parse_args()
    if args.images:
        assert sys.platform.startswith('linux') and os.getenv('GITHUB_ACTIONS') == 'true'
        assert core.PG_TOOL_CONTAINER and core.PG_TOOL_CONTAINER.startswith('configured-image-')
    assert core.HOST == '127.0.0.1'
    core.value('postgres', 'SHOW server_version_num;', 170012)
    core.prepare_roles()
    db = core.UPGRADE
    for adapter in ('owner-enrollment', 'device-auth', 'owner-auth'):
        core.sql(db, (core.ROOT / f'server/db/bootstrap-{adapter}.sql').read_text())
    core.migrate(db, core.ROOT / 'server/migrations')
    logins = [f'image_{role}_{core.SUFFIX}' for role in ('enrollment', 'owner', 'device')]
    for login, group in zip(logins, ('pos_owner_enrollment', 'pos_owner_auth', 'pos_device_auth')):
        core.sql('postgres', f"CREATE ROLE {login} LOGIN PASSWORD '{core.PASSWORD}';"
                 f"GRANT {group} TO {login} WITH INHERIT TRUE, SET FALSE;")
    # Purpose-built synthetic outbox fixture, no sale, email or customer data.
    tenant, store, user, member, event, outbox, category = map(core.id_, range(9001, 9008))
    core.sql(db, f"""
        INSERT INTO pos.tenants(id,name,status) VALUES ({tenant},'Image QA','ACTIVE');
        INSERT INTO pos.stores(tenant_id,id,name,timezone,day_cutoff,status)
            VALUES ({tenant},{store},'Image QA','Asia/Vientiane','00:00','ACTIVE');
        INSERT INTO pos.users(id,status) VALUES ({user},'ACTIVE');
        INSERT INTO pos.memberships(tenant_id,id,user_id,role,display_name,status)
            VALUES ({tenant},{member},{user},'OWNER','Image QA','ACTIVE');
        INSERT INTO pos.store_memberships(tenant_id,store_id,membership_id)
            VALUES ({tenant},{store},{member});
        INSERT INTO pos.categories(tenant_id,id,name,sort_order)
            VALUES ({tenant},{category},'Image QA category',0);
        INSERT INTO pos.store_event_stream(tenant_id,store_id,cursor,event_id,event_type,
             aggregate_id,aggregate_version,audience,payload) VALUES
             ({tenant},{store},1,{event},'catalog.updated',{store},1,
              '{{"roles":["OWNER","STAFF"],"capability":"catalog.read"}}',
              jsonb_build_object('resource_id',{category}::uuid,'change','catalog.category_saved',
                                 'catalog_version',1,'routing_version',1));
        INSERT INTO pos.outbox_events(tenant_id,store_id,id,event_id,consumer)
            VALUES ({tenant},{store},{outbox},{event},'store_notifications');
    """)
    base = args.native or Path('/unused')
    run_staging_process(base / 'pos-api', health_dsn=dsn('pos_health', 'pos_health', db),
                        enrollment_dsn=dsn(logins[0], core.PASSWORD, db),
                        owner_dsn=dsn(logins[1], core.PASSWORD, db),
                        device_dsn=dsn(logins[2], core.PASSWORD, db),
                        runtime_dsn=dsn(core.APP, core.PASSWORD, db),
                        image='pos-api:smoke' if args.images else None)
    def pending_count():
        return int(core.sql(db, f"SELECT count(*) FROM pos.outbox_events WHERE id={outbox} AND delivery_status='PENDING';"))
    scope = dict(zip(('tenant_id', 'store_id', 'user_id', 'membership_id'),
                     (x.strip("'") for x in (tenant, store, user, member))))
    run_worker_process(base / 'pos-worker', worker_dsn=dsn(core.WORKER, core.PASSWORD, db),
                       scope=scope, pending_count=pending_count,
                       image='pos-worker:smoke' if args.images else None)
    core.value(db, f"SELECT delivery_status||':'||attempts::text FROM pos.outbox_events WHERE id={outbox};", 'PUBLISHED:1')
    print('PASS configured service fixture:', 'local images' if args.images else 'native binaries')


if __name__ == '__main__':
    main()
