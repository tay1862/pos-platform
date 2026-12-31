import 'package:flutter_test/flutter_test.dart';
import 'package:pos_backoffice/catalog/owner_catalog_configuration.dart';
import 'package:pos_backoffice/catalog/owner_catalog_drafts.dart';

const _scope = (tenantId: 'tenant-fixture', storeId: 'branch-fixture');
const _category = CategorySettings(
  'category-a',
  'Fixture food',
  7,
  sortOrder: 12,
  archived: false,
);
const _group = ModifierGroupSettings(
  'group-a',
  'Fixture extras',
  3,
  minSelect: 1,
  maxSelect: 2,
  options: [
    ModifierOptionSettings('option-a', 'Egg', 5000, true),
    ModifierOptionSettings('option-b', 'Ice', -2000, false),
  ],
);

void main() {
  test('category draft preserves original scope and version, previews one rank change', () {
    final draft = CategoryFormDraft.fromExisting(_scope, _category);
    expect(draft.scope, _scope);
    expect(draft.expectedVersion, 7);
    expect(draft.preview()!.changed, false);
    final changed = draft.copyWith(name: ' Fixture food ', sortOrderText: '-3');
    expect(changed.preview(), (
      name: 'Fixture food',
      sortOrder: -3,
      archived: false,
      changed: true,
    ));
    expect(changed.copyWith(archived: true).preview()!.archived, true);
    expect(draft.preview()!.sortOrder, 12);
    expect(draft.original!.archived, false);
  });

  test('strict bounded integer inputs allow exact zero and signed values', () {
    expect(catalogDraftCategoryOrder('-2147483648'), -2147483648);
    expect(catalogDraftCategoryOrder('2147483647'), 2147483647);
    expect(catalogDraftCategoryOrder('2147483648'), isNull);
    expect(catalogDraftOptionPrice('-9007199254740991'), -9007199254740991);
    expect(catalogDraftOptionPrice('9007199254740991'), 9007199254740991);
    expect(catalogDraftOptionPrice('9007199254740992'), isNull);
    expect(catalogDraftOptionPrice('0'), 0);
    for (final invalid in ['', '1.5', '1e3', '2,500', '2 500', '+', 'NaN']) {
      expect(catalogDraftOptionPrice(invalid), isNull);
    }
    expect(catalogDraftSelectionCount('-1'), isNull);
    expect(catalogDraftSelectionCount('0'), 0);
  });

  test(
    'category names normalize, reject internal control and overlong input',
    () {
      final draft = CategoryFormDraft.fromExisting(_scope, _category);
      expect(catalogDraftName('  ອາຫານ  '), 'ອາຫານ');
      expect(catalogDraftName(''), isNull);
      expect(catalogDraftName('food\nmenu'), isNull);
      expect(catalogDraftName(List.filled(121, 'ກ').join()), isNull);
      final invalid = draft.copyWith(name: ' ', sortOrderText: '1.2');
      expect(invalid.validate().map((issue) => issue.problem), [
        CatalogDraftProblem.name,
        CatalogDraftProblem.categoryOrder,
      ]);
      expect(invalid.preview(), isNull);
    },
  );

  test(
    'modifier reorder preserves IDs and stable original state, signed preview',
    () {
      final draft = ModifierGroupFormDraft.fromExisting(_scope, _group);
      expect(draft.expectedVersion, 3);
      expect(draft.preview()!.changed, false);
      final changed = draft.copyWith(
        options: [
          draft.options[1].copyWith(active: true),
          draft.options[0].copyWith(priceDeltaText: '0'),
        ],
      );
      final preview = changed.preview()!;
      expect(preview.changed, true);
      expect(preview.options.map((value) => value.id), [
        'option-b',
        'option-a',
      ]);
      expect(preview.options.map((value) => value.priceDeltaLak), [-2000, 0]);
      expect(draft.options[1].active, false);
      expect(draft.original!.options[0].priceDeltaLak, 5000);
      expect(() => preview.options.clear(), throwsUnsupportedError);
    },
  );

  test('modifier invalid selection constraints and missing retained option are visible', () {
    final draft = ModifierGroupFormDraft.fromExisting(_scope, _group);
    final invalid = draft.copyWith(
      minSelectText: '2',
      maxSelectText: '3',
      options: [draft.options.first.copyWith(active: false)],
    );
    expect(
      invalid.validate().map((issue) => issue.problem),
      containsAll([
        CatalogDraftProblem.selectionRange,
        CatalogDraftProblem.inactiveRequirement,
        CatalogDraftProblem.missingRetainedOption,
      ]),
    );
    expect(invalid.preview(), isNull);
    final explicitInactive = draft.copyWith(
      minSelectText: '0',
      options: [
        draft.options.first.copyWith(active: false),
        draft.options.last,
      ],
    );
    expect(
      explicitInactive.preview()!.options.every((option) => !option.active),
      true,
    );
  });

  test(
    'modifier duplicate row, invalid option name and amount report row index',
    () {
      final draft = ModifierGroupFormDraft.fromExisting(_scope, _group);
      final invalid = draft.copyWith(
        options: [
          draft.options.first,
          draft.options.first.copyWith(name: '', priceDeltaText: '1.1'),
        ],
      );
      expect(
        invalid.validate(),
        containsAll([
          (problem: CatalogDraftProblem.duplicateOption, optionIndex: 1),
          (problem: CatalogDraftProblem.optionName, optionIndex: 1),
          (problem: CatalogDraftProblem.optionPrice, optionIndex: 1),
          (
            problem: CatalogDraftProblem.missingRetainedOption,
            optionIndex: null,
          ),
        ]),
      );
      expect(invalid.preview(), isNull);
    },
  );

  test(
    'new category draft has version zero, identity mismatch refuses preview',
    () {
      const created = CategoryFormDraft(
        scope: _scope,
        id: 'new-category',
        name: 'New food',
        sortOrderText: '0',
        archived: false,
      );
      expect(created.expectedVersion, 0);
      expect(created.preview()!.changed, true);
      const inconsistent = CategoryFormDraft(
        scope: _scope,
        id: 'another-category',
        original: _category,
        name: 'New food',
        sortOrderText: '0',
        archived: false,
      );
      expect(inconsistent.preview(), isNull);
      expect(inconsistent.validate(), [
        (problem: CatalogDraftProblem.identity, optionIndex: null),
      ]);
    },
  );
  test(
    'modifier draft owns an immutable baseline even if caller list changes',
    () {
      final options = List<ModifierOptionSettings>.of(_group.options);
      final settings = ModifierGroupSettings(
        'mutable-fixture',
        'Options',
        1,
        minSelect: 1,
        maxSelect: 2,
        options: options,
      );
      final draft = ModifierGroupFormDraft.fromExisting(_scope, settings);
      options.clear();
      expect(draft.original!.options.length, 2);
      expect(draft.preview()!.changed, false);
      expect(() => draft.original!.options.clear(), throwsUnsupportedError);
    },
  );
  test(
    'new modifier group supports empty zero bounds and exact option values',
    () {
      final created = ModifierGroupFormDraft(
        scope: _scope,
        id: 'new-group',
        name: 'New extras',
        minSelectText: '0',
        maxSelectText: '0',
        options: const [],
      );
      expect(created.expectedVersion, 0);
      expect(created.preview()!.changed, true);
      expect(created.preview()!.options, isEmpty);
      expect(created.copyWith(maxSelectText: '1').preview(), isNull);
      const first = ModifierOptionFormDraft(
        id: 'new-option-1',
        name: 'Extra',
        priceDeltaText: '9007199254740991',
        active: true,
      );
      const second = ModifierOptionFormDraft(
        id: 'new-option-2',
        name: 'Less',
        priceDeltaText: '-9007199254740991',
        active: false,
      );
      final populated = created
          .appendNewOption(first)!
          .appendNewOption(second)!
          .copyWith(minSelectText: '1', maxSelectText: '2');
      expect(populated.preview()!.options.map((value) => value.priceDeltaLak), [
        9007199254740991,
        -9007199254740991,
      ]);
      expect(populated.copyWith(minSelectText: '2').preview(), isNull);
      expect(populated.copyWith(maxSelectText: '2147483648').preview(), isNull);
      expect(populated.appendNewOption(first), isNull);
      expect(created.preview()!.options, isEmpty);
    },
  );

  test('draft-only option operations retain history and support ordered unsaved edits', () {
    final original = ModifierGroupFormDraft.fromExisting(_scope, _group);
    const pending = ModifierOptionFormDraft(
      id: 'new-option',
      name: '',
      priceDeltaText: '0',
      active: true,
    );
    final extended = original.appendNewOption(pending)!;
    expect(extended.preview(), isNull);
    expect(extended.removeNewOption('option-a'), isNull);
    expect(extended.removeNewOption('unknown'), isNull);
    expect(extended.appendNewOption(original.options.first), isNull);
    expect(extended.appendNewOption(pending.copyWith(name: 'More')), isNull);
    expect(extended.moveOption(-1, 0), isNull);
    expect(extended.moveOption(0, 3), isNull);
    final reordered = extended.moveOption(2, 0)!;
    expect(reordered.options.map((value) => value.id), [
      'new-option',
      'option-a',
      'option-b',
    ]);
    expect(reordered.moveOption(0, 2)!.options.map((value) => value.id), [
      'option-a',
      'option-b',
      'new-option',
    ]);
    expect(reordered.removeNewOption('new-option')!.preview()!.changed, false);
    expect(original.options.map((value) => value.id), ['option-a', 'option-b']);
    expect(original.moveOption(0, 0), same(original));
  });
}
