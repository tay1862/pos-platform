import 'dart:io';

import 'package:pos_backoffice/catalog/owner_catalog_configuration.dart';
import 'package:pos_backoffice/catalog/owner_catalog_drafts.dart';

void check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

void main() {
  const scope = (tenantId: 'synthetic-tenant', storeId: 'synthetic-store');
  const category = CategorySettings(
    'c',
    'Food',
    4,
    sortOrder: 7,
    archived: false,
  );
  final base = CategoryFormDraft.fromExisting(scope, category);
  check(
    base.expectedVersion == 4 &&
        base.scope == scope &&
        !base.preview()!.changed,
    'original category scope/version',
  );
  final edit = base.copyWith(name: ' Food ', sortOrderText: '-2147483648');
  check(
    edit.preview()!.sortOrder == -2147483648 &&
        edit.preview()!.changed &&
        base.preview()!.sortOrder == 7,
    'one rank preview, original unchanged',
  );
  check(
    edit.copyWith(sortOrderText: '2147483648').preview() == null,
    'reject rank overflow',
  );
  check(
    catalogDraftOptionPrice('-9007199254740991') == -9007199254740991 &&
        catalogDraftOptionPrice('9007199254740992') == null &&
        catalogDraftOptionPrice('1.5') == null &&
        catalogDraftOptionPrice('0') == 0,
    'whole signed kip',
  );
  check(
    catalogDraftName('ອາຫານ') == 'ອາຫານ' &&
        catalogDraftName('food\nmenu') == null,
    'names',
  );
  const group = ModifierGroupSettings(
    'g',
    'Options',
    3,
    minSelect: 1,
    maxSelect: 2,
    options: [
      ModifierOptionSettings('a', 'Extra', 5000, true),
      ModifierOptionSettings('b', 'Less', -2000, false),
    ],
  );
  final draft = ModifierGroupFormDraft.fromExisting(scope, group);
  check(
    !draft.preview()!.changed && draft.expectedVersion == 3,
    'original group',
  );
  final changed = draft.copyWith(
    options: [
      draft.options.last.copyWith(active: true),
      draft.options.first.copyWith(priceDeltaText: '0'),
    ],
  );
  check(
    changed.preview()!.changed &&
        changed.preview()!.options.first.id == 'b' &&
        changed.preview()!.options.first.priceDeltaLak == -2000 &&
        draft.options.last.active == false,
    'ordered signed preview, stable IDs',
  );
  final invalid = draft.copyWith(
    minSelectText: '2',
    maxSelectText: '3',
    options: [draft.options.first.copyWith(active: false)],
  );
  final issues = invalid.validate().map((issue) => issue.problem).toSet();
  check(
    invalid.preview() == null &&
        issues.containsAll([
          CatalogDraftProblem.inactiveRequirement,
          CatalogDraftProblem.selectionRange,
          CatalogDraftProblem.missingRetainedOption,
        ]),
    'bounds and retained option',
  );
  final duplicates = draft.copyWith(
    options: [
      draft.options.first,
      draft.options.first.copyWith(name: '', priceDeltaText: '1.2'),
    ],
  );
  check(
    duplicates.preview() == null &&
        duplicates.validate().contains((
          problem: CatalogDraftProblem.duplicateOption,
          optionIndex: 1,
        )),
    'row duplicate',
  );
  final inactive = draft.copyWith(
    minSelectText: '0',
    options: [draft.options.first.copyWith(active: false), draft.options.last],
  );
  check(
    inactive.preview()!.options.every((option) => !option.active),
    'explicit disabling',
  );
  final created = ModifierGroupFormDraft(
    scope: scope,
    id: 'new-group',
    name: 'New group',
    minSelectText: '0',
    maxSelectText: '0',
    options: const [],
  );
  check(
    created.expectedVersion == 0 &&
        created.preview()!.changed &&
        created.preview()!.options.isEmpty &&
        created.copyWith(maxSelectText: '1').preview() == null,
    'new group empty bounds',
  );
  const pending = ModifierOptionFormDraft(
    id: 'new-option',
    name: '',
    priceDeltaText: '0',
    active: true,
  );
  final extended = draft.appendNewOption(pending)!;
  check(
    extended.preview() == null &&
        extended.removeNewOption('a') == null &&
        extended.appendNewOption(pending) == null &&
        extended.removeNewOption('new-option')!.preview()!.changed == false,
    'unsaved option add/remove, retained identity',
  );
  final moved = extended.moveOption(2, 0)!;
  check(
    moved.options.first.id == 'new-option' &&
        moved.moveOption(0, 2)!.options.last.id == 'new-option' &&
        moved.moveOption(0, 3) == null &&
        draft.options.first.id == 'a',
    'ordered draft operation preserves baseline',
  );
  stdout.writeln(
    'PASS 13 direct Dart checks: local drafts, scope/version, rank, integer LAK, names, order, identities, bounds and explicit disable',
  );
}
