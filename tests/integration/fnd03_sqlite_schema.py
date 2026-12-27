"""FND-03 SQLite schema contract checks, not Flutter/Drift or device benchmarks."""
import pathlib
import sqlite3
import subprocess
import sys
import tempfile
import unittest
import uuid

SCHEMA = pathlib.Path(__file__).resolve().parents[2] / 'packages/local_store/lib/src/schema.drift'
MAX_LAK = 9_007_199_254_740_991


def key(value):
    return str(uuid.uuid5(uuid.NAMESPACE_URL, 'synthetic-pos/' + value))


SCOPE_A = tuple(map(key, ('tenant-a', 'store-a', 'user-a')))
SCOPE_B = SCOPE_A[:2] + (key('user-b'),)
SCOPE_C = (SCOPE_A[0], key('store-b'), SCOPE_A[2])
SCOPE_D = (key('tenant-b'), SCOPE_A[1], SCOPE_A[2])
CAT = key('category')
DRAFT = key('draft')
LINE = key('line')
PRODUCT = key('product-0')
STATION = key('kitchen')


def connect(path):
    db = sqlite3.connect(path)
    db.execute('PRAGMA foreign_keys=ON')
    db.execute('PRAGMA journal_mode=WAL')
    db.execute('PRAGMA synchronous=FULL')
    assert db.execute('PRAGMA foreign_keys').fetchone() == (1,)
    return db


def seed(db, scope, count):
    db.execute('INSERT INTO local_categories VALUES (?,?,?,?,?,?)', (*scope, CAT, 'ອາຫານທົດລອງ', 1))
    rows = []
    for i in range(count):
        sku = f'FIXTURE-{i:04d}'
        lo = f'{("ກາເຟ" if i % 3 == 0 else "ອາຫານ")} {i:04d}'
        en = f'{("Coffee" if i % 3 == 0 else "Food")} {i:04d}'
        th = f'{("กาแฟ" if i % 3 == 0 else "อาหาร")} {i:04d}'
        search = ' '.join((sku, lo, en, th)).casefold()
        rows.append((*scope, key(f'product-{i}'), CAT, sku, sku.casefold(), lo, en, th, search,
                     10_000 + 100 * i, 1, STATION, None, int(i % 7 != 0), 0))
    db.executemany('INSERT INTO local_products VALUES (' + ','.join('?' * len(rows[0])) + ')', rows)
    db.commit()


def search(db, scope, query):
    return db.execute('''SELECT sku, available FROM local_products
                         WHERE tenant_id=? AND store_id=? AND user_id=? AND archived=0
                           AND instr(search_key, ?) > 0
                         ORDER BY name_lo,product_id''', (*scope, query.casefold())).fetchall()


def draft(db, scope):
    db.execute('INSERT INTO local_drafts VALUES (?,?,?,?,?,?,?,?,?)',
               (*scope, DRAFT, None, None, 'DRAFT', 1, 1))
    db.execute('INSERT INTO draft_lines VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
               (*scope, DRAFT, LINE, PRODUCT, 'ກາເຟ 0000', 1, STATION, 10000, 5000, '["extra"]', 'synthetic note', 2))


def owned_active_drafts(db, scope):
    return db.execute('''SELECT draft_id FROM local_drafts WHERE tenant_id=? AND store_id=?
                         AND user_id=? AND state='DRAFT' ''', scope).fetchall()


class LocalSchemaTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.path = pathlib.Path(self.tmp.name) / 'fixture.sqlite'
        self.db = connect(self.path)
        self.addCleanup(lambda: self.db.close())
        self.db.executescript(SCHEMA.read_text(encoding='utf-8'))

    def test_fixture_157_and_lao_thai_english_sku(self):
        seed(self.db, SCOPE_A, 157)
        self.assertEqual(len(search(self.db, SCOPE_A, '')), 157)
        self.assertEqual(len(search(self.db, SCOPE_A, 'ກາເຟ')), 53)
        self.assertEqual(len(search(self.db, SCOPE_A, 'กาแฟ')), 53)
        self.assertEqual(len(search(self.db, SCOPE_A, 'COFFEE')), 53)
        self.assertEqual(search(self.db, SCOPE_A, 'fixture-0000'), [('FIXTURE-0000', 0)])
        self.assertEqual(search(self.db, SCOPE_A, "' OR 1=1 --"), [])

    def test_fixture_5000_deterministic_order(self):
        seed(self.db, SCOPE_A, 5000)
        self.assertEqual(len(search(self.db, SCOPE_A, '')), 5000)
        self.assertEqual(len(search(self.db, SCOPE_A, 'coffee')), 1667)
        self.assertEqual(search(self.db, SCOPE_A, 'fixture-4999'), [('FIXTURE-4999', int(4999 % 7 != 0))])
        self.assertEqual(search(self.db, SCOPE_A, ''), search(self.db, SCOPE_A, ''))

    def test_same_ids_and_skus_do_not_collide_across_scopes(self):
        for scope in (SCOPE_A, SCOPE_B, SCOPE_C, SCOPE_D):
            seed(self.db, scope, 3)
            draft(self.db, scope)
        self.db.commit()
        for scope in (SCOPE_A, SCOPE_B, SCOPE_C, SCOPE_D):
            self.assertEqual(len(search(self.db, scope, '')), 3)
            self.assertEqual(owned_active_drafts(self.db, scope), [(DRAFT,)])
        self.db.execute('UPDATE local_drafts SET state=\'QUARANTINED\' WHERE tenant_id=? AND store_id=? AND user_id=? AND draft_id=?', (*SCOPE_B, DRAFT))
        self.db.commit()
        self.assertEqual(owned_active_drafts(self.db, SCOPE_B), [])
        self.assertEqual(owned_active_drafts(self.db, SCOPE_A), [(DRAFT,)])
        self.assertEqual(owned_active_drafts(self.db, SCOPE_C), [(DRAFT,)])
        self.assertEqual(owned_active_drafts(self.db, SCOPE_D), [(DRAFT,)])
        self.assertEqual(owned_active_drafts(self.db, (*SCOPE_A[:2], key('unassigned'))), [])

    def test_cross_scope_draft_line_and_catalog_foreign_keys_rejected(self):
        seed(self.db, SCOPE_A, 1)
        draft(self.db, SCOPE_A)
        self.db.commit()
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute('INSERT INTO draft_lines VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
                            (*SCOPE_B, DRAFT, LINE, PRODUCT, 'example', 1, STATION, 1, 0, '[]', '', 1))
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute('INSERT INTO local_modifier_groups VALUES (?,?,?,?,?,?,?,?,?)',
                            (*SCOPE_B, PRODUCT, key('group'), 'extra', 0, 1, 1))
        self.assertEqual(self.db.execute('PRAGMA foreign_key_check').fetchall(), [])

    def test_scoped_modifier_groups_and_options_cascade_with_catalog(self):
        seed(self.db, SCOPE_A, 1)
        group = key('extra-group')
        option = key('extra-option')
        self.db.execute('INSERT INTO local_modifier_groups VALUES (?,?,?,?,?,?,?,?,?)',
                        (*SCOPE_A, PRODUCT, group, 'Extra', 1, 1, 1))
        self.db.execute('INSERT INTO local_modifier_options VALUES (?,?,?,?,?,?,?,?,?)',
                        (*SCOPE_A, PRODUCT, group, option, 'Milk', 5000, 1))
        self.db.commit()
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute('INSERT INTO local_modifier_options VALUES (?,?,?,?,?,?,?,?,?)',
                            (*SCOPE_B, PRODUCT, group, option, 'Milk', 5000, 1))
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute('UPDATE local_modifier_groups SET max_options=0')
        self.db.execute('DELETE FROM local_products WHERE tenant_id=? AND store_id=? AND user_id=?', SCOPE_A)
        self.db.commit()
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM local_modifier_groups').fetchone(), (0,))
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM local_modifier_options').fetchone(), (0,))

    def test_atomic_catalog_replacement_rolls_back_on_invalid_row(self):
        seed(self.db, SCOPE_A, 157)
        with self.assertRaises(sqlite3.IntegrityError):
            with self.db:
                self.db.execute('DELETE FROM local_products WHERE tenant_id=? AND store_id=? AND user_id=?', SCOPE_A)
                self.db.execute('INSERT INTO local_products VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
                                (*SCOPE_A, PRODUCT, CAT, 'INVALID', 'invalid', 'ກາເຟ', 'Coffee', 'กาแฟ', 'coffee', -1, 1, STATION, None, 1, 0))
        self.assertEqual(len(search(self.db, SCOPE_A, '')), 157)

    def test_catalog_replacement_keeps_draft_snapshot(self):
        seed(self.db, SCOPE_A, 1)
        draft(self.db, SCOPE_A)
        self.db.commit()
        self.db.execute('DELETE FROM local_products WHERE tenant_id=? AND store_id=? AND user_id=?', SCOPE_A)
        self.db.execute('DELETE FROM local_categories WHERE tenant_id=? AND store_id=? AND user_id=?', SCOPE_A)
        self.db.commit()
        self.assertEqual(search(self.db, SCOPE_A, ''), [])
        self.assertEqual(self.db.execute('SELECT product_name,unit_base_lak,unit_modifier_lak,quantity FROM draft_lines WHERE tenant_id=? AND store_id=? AND user_id=?', SCOPE_A).fetchone(), ('ກາເຟ 0000', 10000, 5000, 2))
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute('DELETE FROM local_drafts WHERE tenant_id=? AND store_id=? AND user_id=?', SCOPE_A)
        self.assertEqual(self.db.execute('PRAGMA foreign_key_check').fetchall(), [])

    def test_integer_quantity_money_and_target_constraints(self):
        draft(self.db, SCOPE_A)
        self.db.commit()
        changes = [
            ('quantity', 0), ('quantity', 100), ('unit_base_lak', -1),
            ('unit_base_lak', MAX_LAK), ('unit_base_lak', 1.5),
            ('modifier_snapshot_json', '{}'),
        ]
        for col, value in changes:
            with self.subTest(col=col, value=value):
                with self.assertRaises(sqlite3.IntegrityError):
                    self.db.execute(f'UPDATE draft_lines SET {col}=? WHERE tenant_id=? AND store_id=? AND user_id=?', (value, *SCOPE_A))
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute('UPDATE local_drafts SET target_ticket_id=?,new_ticket_name=? WHERE tenant_id=? AND store_id=? AND user_id=?', (key('existing'), 'new', *SCOPE_A))
        self.assertEqual(self.db.execute('SELECT quantity,unit_base_lak,unit_modifier_lak FROM draft_lines').fetchone(), (2, 10000, 5000))

    def test_transaction_and_reopen_retain_only_committed_lines(self):
        draft(self.db, SCOPE_A)
        self.db.commit()
        with self.assertRaises(sqlite3.IntegrityError):
            with self.db:
                self.db.execute('UPDATE draft_lines SET quantity=3')
                self.db.execute('UPDATE draft_lines SET quantity=0')
        self.db.close()
        self.db = connect(self.path)
        self.assertEqual(self.db.execute('SELECT quantity FROM draft_lines').fetchone(), (2,))
        self.assertEqual(self.db.execute('PRAGMA integrity_check').fetchone(), ('ok',))

    def test_isolated_process_exit_recovers_uncommitted_change(self):
        # A subprocess is an approximation of process loss, not proof of mobile OS behavior.
        draft(self.db, SCOPE_A)
        self.db.commit()
        self.db.close()
        proc = subprocess.run([sys.executable, '-c', '''import os,sqlite3,sys
c=sqlite3.connect(sys.argv[1]); c.execute('PRAGMA foreign_keys=ON'); c.execute('PRAGMA journal_mode=WAL')
c.execute('PRAGMA synchronous=FULL'); c.execute('BEGIN IMMEDIATE'); c.execute('UPDATE draft_lines SET quantity=4'); c.commit()
c.execute('BEGIN IMMEDIATE'); c.execute('UPDATE draft_lines SET quantity=7'); os._exit(23)
''', str(self.path)], check=False)
        self.assertEqual(proc.returncode, 23)
        self.db = connect(self.path)
        self.assertEqual(self.db.execute('SELECT quantity FROM draft_lines').fetchone(), (4,))
        self.assertEqual(self.db.execute('PRAGMA integrity_check').fetchone(), ('ok',))


if __name__ == '__main__':
    unittest.main(verbosity=2)
