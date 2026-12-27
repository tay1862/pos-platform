import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';

import 'database.dart';

const _maxLak = 9007199254740991;
final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

String _checkedId(String id) {
  if (!_uuid.hasMatch(id)) throw ArgumentError.value(id, 'id');
  return id;
}

int _checkedAdd(int left, int right) {
  if (left < 0 || right < 0 || left > _maxLak - right) {
    throw StateError('LAK total exceeds the safe integer range');
  }
  return left + right;
}

int _lineTotal(int base, int modifier, int quantity) {
  final price = _checkedAdd(base, modifier);
  if (quantity < 1 || quantity > 99 || price > _maxLak ~/ quantity) {
    throw StateError('Invalid draft quantity or amount');
  }
  return price * quantity;
}

/// This fixture scope is not an authentication credential. Real tenant/store/
/// user authorization is supplied and checked in later implementation tasks.
class LocalScope {
  LocalScope(String tenantId, String storeId, String userId)
    : tenantId = _checkedId(tenantId),
      storeId = _checkedId(storeId),
      userId = _checkedId(userId);
  final String tenantId, storeId, userId;
  List<String> get _values => [tenantId, storeId, userId];
  List<Variable<Object>> get _variables => [
    for (final value in _values) Variable<String>(value),
  ];
}

class CachedProduct {
  const CachedProduct({
    required this.id,
    required this.sku,
    required this.nameLo,
    required this.nameEn,
    required this.nameTh,
    required this.priceLak,
    required this.version,
    required this.stationId,
    required this.available,
  });
  final String id, sku, nameLo, nameEn, nameTh, stationId;
  final int priceLak, version;
  final bool available;

  factory CachedProduct._from(QueryRow row) => CachedProduct(
    id: row.read<String>('product_id'),
    sku: row.read<String>('sku'),
    nameLo: row.read<String>('name_lo'),
    nameEn: row.read<String>('name_en'),
    nameTh: row.read<String>('name_th'),
    priceLak: row.read<int>('price_lak'),
    version: row.read<int>('version'),
    stationId: row.read<String>('station_id'),
    available: row.read<int>('available') == 1,
  );
}

class DraftLineSnapshot {
  const DraftLineSnapshot({
    required this.id,
    required this.productName,
    required this.quantity,
    required this.unitBaseLak,
    required this.unitModifierLak,
    required this.note,
    required this.modifierSnapshot,
  });
  final String id, productName, note, modifierSnapshot;
  final int quantity, unitBaseLak, unitModifierLak;
  int get totalLak => _lineTotal(unitBaseLak, unitModifierLak, quantity);

  factory DraftLineSnapshot._from(QueryRow row) => DraftLineSnapshot(
    id: row.read<String>('line_id'),
    productName: row.read<String>('product_name'),
    quantity: row.read<int>('quantity'),
    unitBaseLak: row.read<int>('unit_base_lak'),
    unitModifierLak: row.read<int>('unit_modifier_lak'),
    note: row.read<String>('note'),
    modifierSnapshot: row.read<String>('modifier_snapshot_json'),
  );
}

/// Native, isolated synthetic store. No auth, network mutation, checkout,
/// printing, or actual restaurant records. Writes finish before success is
/// returned to the caller; app-level durable feedback is integrated later.
class SyntheticLocalStore {
  SyntheticLocalStore.open(File file, this.scope)
    : _db = LocalDatabase.open(file);
  final LocalDatabase _db;
  final LocalScope scope;
  static const _where = 'tenant_id=? AND store_id=? AND user_id=?';
  static const _category = '00000000-0000-4000-8000-000000000001';
  static const _station = '00000000-0000-4000-8000-000000000002';
  static const _group = '00000000-0000-4000-8000-000000000003';
  static const _option = '00000000-0000-4000-8000-000000000004';

  Future<void> close() => _db.close();

  static String _productId(int i) =>
      '00000001-0000-4000-8000-${i.toString().padLeft(12, '0')}';

  /// Do not regenerate the fixture on every warm start. A different fixture
  /// size is an explicit synthetic catalog replacement, never a draft reset.
  Future<int> catalogCount() async {
    final row = await _db
        .customSelect(
          'SELECT COUNT(*) AS product_count FROM local_products WHERE $_where',
          variables: scope._variables,
        )
        .getSingle();
    return row.read<int>('product_count');
  }

  Future<bool> ensureCatalog(int count) async {
    if (count != 157 && count != 5000) throw ArgumentError.value(count);
    if (await catalogCount() == count) return true;
    await seedCatalog(count);
    return false;
  }

  /// Fixture replacement is scoped, atomic, and never deletes local drafts.
  Future<void> seedCatalog(int count) async {
    if (count != 157 && count != 5000) throw ArgumentError.value(count);
    await _db.transaction(() async {
      await _db.customUpdate(
        'DELETE FROM local_products WHERE $_where',
        variables: scope._variables,
        updates: {
          _db.localProducts,
          _db.localModifierGroups,
          _db.localModifierOptions,
        },
        updateKind: UpdateKind.delete,
      );
      await _db.customUpdate(
        'DELETE FROM local_categories WHERE $_where',
        variables: scope._variables,
        updates: {_db.localCategories},
        updateKind: UpdateKind.delete,
      );
      await _db.batch((batch) {
        batch.customStatement(
          'INSERT INTO local_categories VALUES (?,?,?,?,?,?)',
          [...scope._values, _category, 'ອາຫານທົດລອງ', 1],
          [TableUpdate.onTable(_db.localCategories, kind: UpdateKind.insert)],
        );
        for (var i = 0; i < count; i++) {
          final sku = 'FIXTURE-${i.toString().padLeft(4, '0')}';
          final lo = '${i % 3 == 0 ? 'ກາເຟ' : 'ອາຫານ'} $i';
          final en = '${i % 3 == 0 ? 'Coffee' : 'Food'} $i';
          final th = '${i % 3 == 0 ? 'กาแฟ' : 'อาหาร'} $i';
          batch.customStatement(
            'INSERT INTO local_products VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
            [
              ...scope._values,
              _productId(i),
              _category,
              sku,
              sku.toLowerCase(),
              lo,
              en,
              th,
              '$sku $lo $en $th'.toLowerCase(),
              10000 + 100 * i,
              1,
              _station,
              null,
              i % 7 == 0 ? 0 : 1,
              0,
            ],
            [TableUpdate.onTable(_db.localProducts, kind: UpdateKind.insert)],
          );
          if (i % 10 == 0) {
            batch.customStatement(
              'INSERT INTO local_modifier_groups VALUES (?,?,?,?,?,?,?,?,?)',
              [...scope._values, _productId(i), _group, 'Extra', 0, 1, 1],
              [
                TableUpdate.onTable(
                  _db.localModifierGroups,
                  kind: UpdateKind.insert,
                ),
              ],
            );
            batch.customStatement(
              'INSERT INTO local_modifier_options VALUES (?,?,?,?,?,?,?,?,?)',
              [
                ...scope._values,
                _productId(i),
                _group,
                _option,
                'Milk',
                5000,
                1,
              ],
              [
                TableUpdate.onTable(
                  _db.localModifierOptions,
                  kind: UpdateKind.insert,
                ),
              ],
            );
          }
        }
      });
    });
  }

  Selectable<CachedProduct> _products(String query) => _db
      .customSelect(
        'SELECT * FROM local_products WHERE $_where AND archived=0 '
        'AND instr(search_key, ?) > 0 ORDER BY name_lo, product_id',
        variables: [
          ...scope._variables,
          Variable<String>(query.trim().toLowerCase()),
        ],
        readsFrom: {_db.localProducts},
      )
      .map(CachedProduct._from);

  Future<List<CachedProduct>> search(String query) => _products(query).get();
  Stream<List<CachedProduct>> watchProducts(String query) =>
      _products(query).watch();

  Future<void> createDraft(String draftId) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await _db.customInsert(
      "INSERT INTO local_drafts VALUES (?,?,?,?,NULL,NULL,'DRAFT',?,?)",
      variables: [
        ...scope._variables,
        Variable<String>(_checkedId(draftId)),
        Variable<int>(now),
        Variable<int>(now),
      ],
      updates: {_db.localDrafts},
    );
  }

  /// Stable fixture draft IDs can be opened repeatedly without resetting
  /// acknowledged lines or reviving a quarantined draft.
  Future<void> resumeOrCreateDraft(String draftId) async {
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await _db.transaction(() async {
      await _db.customInsert(
        "INSERT INTO local_drafts VALUES (?,?,?,?,NULL,NULL,'DRAFT',?,?) "
        'ON CONFLICT(tenant_id,store_id,user_id,draft_id) DO NOTHING',
        variables: [
          ...scope._variables,
          Variable<String>(_checkedId(draftId)),
          Variable<int>(now),
          Variable<int>(now),
        ],
        updates: {_db.localDrafts},
      );
      await _requireActive(draftId);
    });
  }

  Future<void> _requireActive(String draftId) async {
    final row = await _db
        .customSelect(
          "SELECT draft_id FROM local_drafts WHERE $_where AND draft_id=? AND state='DRAFT'",
          variables: [
            ...scope._variables,
            Variable<String>(_checkedId(draftId)),
          ],
        )
        .getSingleOrNull();
    if (row == null) throw StateError('No active draft in this scope');
  }

  Future<({String? ticketId, String? newName})> draftTarget(
    String draftId,
  ) async {
    final row = await _db
        .customSelect(
          "SELECT target_ticket_id,new_ticket_name FROM local_drafts WHERE $_where AND draft_id=? AND state='DRAFT'",
          variables: [
            ...scope._variables,
            Variable<String>(_checkedId(draftId)),
          ],
        )
        .getSingle();
    return (
      ticketId: row.readNullable<String>('target_ticket_id'),
      newName: row.readNullable<String>('new_ticket_name'),
    );
  }

  Future<void> setDraftTarget(
    String draftId, {
    String? ticketId,
    String? newName,
  }) async {
    if (ticketId != null && newName != null) {
      throw ArgumentError('Choose one target');
    }
    if (ticketId != null) _checkedId(ticketId);
    final name = newName?.trim();
    if (name != null && (name.isEmpty || name.length > 120)) {
      throw ArgumentError('Invalid ticket name');
    }
    final n = await _db.customUpdate(
      "UPDATE local_drafts SET target_ticket_id=?,new_ticket_name=?,"
      "updated_at_ms=max(updated_at_ms,?) WHERE $_where AND draft_id=? AND state='DRAFT'",
      variables: [
        Variable<String>(ticketId),
        Variable<String>(name),
        Variable<int>(DateTime.now().toUtc().millisecondsSinceEpoch),
        ...scope._variables,
        Variable<String>(_checkedId(draftId)),
      ],
      updates: {_db.localDrafts},
    );
    if (n != 1) throw StateError('No active draft in this scope');
  }

  Future<void> addLine({
    required String draftId,
    required String lineId,
    required String productId,
    required int quantity,
    String note = '',
    String? optionId,
  }) async {
    if (quantity < 1 || quantity > 99 || note.length > 500) {
      throw ArgumentError('Invalid line');
    }
    await _db.transaction(() async {
      await _requireActive(draftId);
      final row = await _db
          .customSelect(
            'SELECT * FROM local_products WHERE $_where AND product_id=? AND available=1 AND archived=0',
            variables: [
              ...scope._variables,
              Variable<String>(_checkedId(productId)),
            ],
          )
          .getSingleOrNull();
      if (row == null) {
        throw StateError('Product is not available in this scope');
      }
      final item = CachedProduct._from(row);
      var modifierLak = 0;
      final options = <Map<String, Object>>[];
      if (optionId != null) {
        final option = await _db
            .customSelect(
              'SELECT option_id, name, add_price_lak FROM local_modifier_options '
              'WHERE $_where AND product_id=? AND option_id=?',
              variables: [
                ...scope._variables,
                Variable<String>(productId),
                Variable<String>(_checkedId(optionId)),
              ],
            )
            .getSingleOrNull();
        if (option == null) {
          throw StateError('Modifier is not available for this product');
        }
        modifierLak = option.read<int>('add_price_lak');
        options.add({
          'id': optionId,
          'name': option.read<String>('name'),
          'price_lak': modifierLak,
        });
      }
      final proposed = _lineTotal(item.priceLak, modifierLak, quantity);
      _checkedAdd(await totalLak(draftId), proposed);
      await _db.customInsert(
        'INSERT INTO draft_lines VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
        variables: [
          ...scope._variables,
          Variable<String>(draftId),
          Variable<String>(_checkedId(lineId)),
          Variable<String>(productId),
          Variable<String>(item.nameLo),
          Variable<int>(item.version),
          Variable<String>(item.stationId),
          Variable<int>(item.priceLak),
          Variable<int>(modifierLak),
          Variable<String>(jsonEncode(options)),
          Variable<String>(note),
          Variable<int>(quantity),
        ],
        updates: {_db.draftLines},
      );
      await _touch(draftId);
    });
  }

  Future<void> _touch(String draftId) async {
    await _db.customUpdate(
      "UPDATE local_drafts SET updated_at_ms=max(updated_at_ms,?) WHERE $_where AND draft_id=? AND state='DRAFT'",
      variables: [
        Variable<int>(DateTime.now().toUtc().millisecondsSinceEpoch),
        ...scope._variables,
        Variable<String>(draftId),
      ],
      updates: {_db.localDrafts},
    );
  }

  Selectable<DraftLineSnapshot> _lines(String draftId) => _db
      .customSelect(
        'SELECT l.* FROM draft_lines l JOIN local_drafts d ON l.tenant_id=d.tenant_id '
        'AND l.store_id=d.store_id AND l.user_id=d.user_id AND l.draft_id=d.draft_id '
        "WHERE l.tenant_id=? AND l.store_id=? AND l.user_id=? AND l.draft_id=? AND d.state='DRAFT' "
        'ORDER BY l.line_id',
        variables: [...scope._variables, Variable<String>(_checkedId(draftId))],
        readsFrom: {_db.draftLines, _db.localDrafts},
      )
      .map(DraftLineSnapshot._from);

  Future<List<DraftLineSnapshot>> draftLines(String draftId) =>
      _lines(draftId).get();
  Stream<List<DraftLineSnapshot>> watchDraft(String draftId) =>
      _lines(draftId).watch();

  Future<int> totalLak(String draftId) async {
    var total = 0;
    for (final line in await draftLines(draftId)) {
      total = _checkedAdd(total, line.totalLak);
    }
    return total;
  }

  Future<void> setQuantity(String draftId, String lineId, int quantity) async {
    if (quantity < 0 || quantity > 99) throw ArgumentError.value(quantity);
    await _db.transaction(() async {
      await _requireActive(draftId);
      final lines = await draftLines(draftId);
      final selected = lines
          .where((line) => line.id == _checkedId(lineId))
          .singleOrNull;
      if (selected == null) throw StateError('No such line in this draft');
      final remaining = await totalLak(draftId) - selected.totalLak;
      if (quantity != 0) {
        _checkedAdd(
          remaining,
          _lineTotal(selected.unitBaseLak, selected.unitModifierLak, quantity),
        );
      }
      await _db.customUpdate(
        quantity == 0
            ? 'DELETE FROM draft_lines WHERE $_where AND draft_id=? AND line_id=?'
            : 'UPDATE draft_lines SET quantity=? WHERE $_where AND draft_id=? AND line_id=?',
        variables: [
          if (quantity != 0) Variable<int>(quantity),
          ...scope._variables,
          Variable<String>(draftId),
          Variable<String>(lineId),
        ],
        updates: {_db.draftLines},
        updateKind: quantity == 0 ? UpdateKind.delete : UpdateKind.update,
      );
      await _touch(draftId);
    });
  }
}
