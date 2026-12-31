import '../auth/owner_gateway.dart';
import 'owner_catalog_configuration.dart';

/// Local form validation only. These drafts do not serialize commands or save.
enum CatalogDraftProblem {
  identity,
  name,
  categoryOrder,
  minimum,
  maximum,
  selectionRange,
  inactiveRequirement,
  duplicateOption,
  missingRetainedOption,
  optionName,
  optionPrice,
}

typedef CatalogDraftIssue = ({CatalogDraftProblem problem, int? optionIndex});

CatalogDraftIssue _issue(CatalogDraftProblem problem, [int? optionIndex]) =>
    (problem: problem, optionIndex: optionIndex);

const _maxLak = 9007199254740991;
const _minI32 = -2147483648;
const _maxI32 = 2147483647;

String? catalogDraftName(String text) {
  final clean = text.trim();
  if (clean.isEmpty ||
      clean.runes.length > 120 ||
      clean.runes.any(
        (rune) => rune < 0x20 || (rune >= 0x7f && rune <= 0x9f),
      )) {
    return null;
  }
  return clean;
}

int? _wholeNumber(String text, int minimum, int maximum) {
  final clean = text.trim();
  // No decimal, exponent, grouping separators or floating-point conversion.
  if (clean.length > 17 || !RegExp(r'^[+-]?[0-9]+$').hasMatch(clean)) {
    return null;
  }
  final value = int.tryParse(clean);
  return value != null && value >= minimum && value <= maximum ? value : null;
}

int? catalogDraftCategoryOrder(String text) =>
    _wholeNumber(text, _minI32, _maxI32);

int? catalogDraftOptionPrice(String text) =>
    _wholeNumber(text, -_maxLak, _maxLak);

int? catalogDraftSelectionCount(String text) => _wholeNumber(text, 0, _maxI32);

bool _validIdentity(
  StoreRef scope,
  String id,
  String? originalId,
  int version,
) =>
    scope.tenantId.isNotEmpty &&
    scope.storeId.isNotEmpty &&
    id.isNotEmpty &&
    (originalId == null ? version == 0 : id == originalId && version >= 1) &&
    version < _maxLak;

/// A change preview for one category, not an atomic multi-category reorder.
typedef CategoryDraftPreview = ({
  String name,
  int sortOrder,
  bool archived,
  bool changed,
});

class CategoryFormDraft {
  const CategoryFormDraft({
    required this.scope,
    required this.id,
    this.original,
    required this.name,
    required this.sortOrderText,
    required this.archived,
  });

  factory CategoryFormDraft.fromExisting(
    StoreRef scope,
    CategorySettings original,
  ) => CategoryFormDraft(
    scope: scope,
    id: original.id,
    original: original,
    name: original.name,
    sortOrderText: '${original.sortOrder}',
    archived: original.archived,
  );

  final StoreRef scope;
  final String id, name, sortOrderText;
  final CategorySettings? original;
  final bool archived;
  int get expectedVersion => original?.version ?? 0;

  CategoryFormDraft copyWith({
    String? name,
    String? sortOrderText,
    bool? archived,
  }) => CategoryFormDraft(
    scope: scope,
    id: id,
    original: original,
    name: name ?? this.name,
    sortOrderText: sortOrderText ?? this.sortOrderText,
    archived: archived ?? this.archived,
  );

  List<CatalogDraftIssue> validate() => List.unmodifiable([
    if (!_validIdentity(scope, id, original?.id, expectedVersion))
      _issue(CatalogDraftProblem.identity),
    if (catalogDraftName(name) == null) _issue(CatalogDraftProblem.name),
    if (catalogDraftCategoryOrder(sortOrderText) == null)
      _issue(CatalogDraftProblem.categoryOrder),
  ]);

  CategoryDraftPreview? preview() {
    if (validate().isNotEmpty) return null;
    final clean = catalogDraftName(name)!;
    final order = catalogDraftCategoryOrder(sortOrderText)!;
    return (
      name: clean,
      sortOrder: order,
      archived: archived,
      changed:
          original == null ||
          clean != original!.name ||
          order != original!.sortOrder ||
          archived != original!.archived,
    );
  }
}

class ModifierOptionFormDraft {
  const ModifierOptionFormDraft({
    required this.id,
    required this.name,
    required this.priceDeltaText,
    required this.active,
  });

  factory ModifierOptionFormDraft.fromExisting(ModifierOptionSettings option) =>
      ModifierOptionFormDraft(
        id: option.id,
        name: option.name,
        priceDeltaText: '${option.priceDeltaLak}',
        active: option.active,
      );

  final String id, name, priceDeltaText;
  final bool active;

  ModifierOptionFormDraft copyWith({
    String? name,
    String? priceDeltaText,
    bool? active,
  }) => ModifierOptionFormDraft(
    id: id,
    name: name ?? this.name,
    priceDeltaText: priceDeltaText ?? this.priceDeltaText,
    active: active ?? this.active,
  );
}

typedef ModifierDraftPreview = ({
  String name,
  int minSelect,
  int maxSelect,
  List<ModifierOptionSettings> options,
  bool changed,
});

/// Preserve original option IDs: disabling is explicit; no silent omission.
/// Option list order represents the proposed display order.
class ModifierGroupFormDraft {
  ModifierGroupFormDraft({
    required this.scope,
    required this.id,
    ModifierGroupSettings? original,
    required this.name,
    required this.minSelectText,
    required this.maxSelectText,
    required Iterable<ModifierOptionFormDraft> options,
  }) : original = original == null
           ? null
           : ModifierGroupSettings(
               original.id,
               original.name,
               original.version,
               minSelect: original.minSelect,
               maxSelect: original.maxSelect,
               options: List.unmodifiable(original.options),
             ),
       options = List.unmodifiable(options);

  factory ModifierGroupFormDraft.fromExisting(
    StoreRef scope,
    ModifierGroupSettings original,
  ) => ModifierGroupFormDraft(
    scope: scope,
    id: original.id,
    original: original,
    name: original.name,
    minSelectText: '${original.minSelect}',
    maxSelectText: '${original.maxSelect}',
    options: original.options.map(ModifierOptionFormDraft.fromExisting),
  );

  final StoreRef scope;
  final String id, name, minSelectText, maxSelectText;
  final ModifierGroupSettings? original;
  final List<ModifierOptionFormDraft> options;
  int get expectedVersion => original?.version ?? 0;

  ModifierGroupFormDraft copyWith({
    String? name,
    String? minSelectText,
    String? maxSelectText,
    Iterable<ModifierOptionFormDraft>? options,
  }) => ModifierGroupFormDraft(
    scope: scope,
    id: id,
    original: original,
    name: name ?? this.name,
    minSelectText: minSelectText ?? this.minSelectText,
    maxSelectText: maxSelectText ?? this.maxSelectText,
    options: options ?? this.options,
  );

  /// Add a not-yet-persisted option, preserving every existing option ID.
  /// The new option may be incomplete while the owner is editing the draft.
  ModifierGroupFormDraft? appendNewOption(ModifierOptionFormDraft option) {
    if (option.id.isEmpty ||
        options.any((value) => value.id == option.id) ||
        (original?.options.any((value) => value.id == option.id) ?? false)) {
      return null;
    }
    return copyWith(options: [...options, option]);
  }

  /// Only a newly added, unsaved option may be removed. Retained options
  /// remain addressable and should be explicitly disabled instead.
  ModifierGroupFormDraft? removeNewOption(String optionId) {
    if (!options.any((value) => value.id == optionId) ||
        (original?.options.any((value) => value.id == optionId) ?? false)) {
      return null;
    }
    return copyWith(options: options.where((value) => value.id != optionId));
  }

  /// Move one option to its final zero-based position in the draft list.
  /// Does not commit or modify the received baseline.
  ModifierGroupFormDraft? moveOption(int from, int to) {
    if (from < 0 || from >= options.length || to < 0 || to >= options.length) {
      return null;
    }
    if (from == to) return this;
    final reordered = options.toList();
    final option = reordered.removeAt(from);
    reordered.insert(to, option);
    return copyWith(options: reordered);
  }

  List<CatalogDraftIssue> validate() {
    final min = catalogDraftSelectionCount(minSelectText);
    final max = catalogDraftSelectionCount(maxSelectText);
    final seen = <String>{};
    final activeCount = options.where((option) => option.active).length;
    final issues = <CatalogDraftIssue>[
      if (!_validIdentity(scope, id, original?.id, expectedVersion))
        _issue(CatalogDraftProblem.identity),
      if (catalogDraftName(name) == null) _issue(CatalogDraftProblem.name),
      if (min == null) _issue(CatalogDraftProblem.minimum),
      if (max == null) _issue(CatalogDraftProblem.maximum),
      if (min != null && max != null && (min > max || max > options.length))
        _issue(CatalogDraftProblem.selectionRange),
      if (min != null && min > activeCount)
        _issue(CatalogDraftProblem.inactiveRequirement),
    ];
    for (var i = 0; i < options.length; i++) {
      final option = options[i];
      if (option.id.isEmpty || !seen.add(option.id)) {
        issues.add(_issue(CatalogDraftProblem.duplicateOption, i));
      }
      if (catalogDraftName(option.name) == null) {
        issues.add(_issue(CatalogDraftProblem.optionName, i));
      }
      if (catalogDraftOptionPrice(option.priceDeltaText) == null) {
        issues.add(_issue(CatalogDraftProblem.optionPrice, i));
      }
    }
    if (original?.options.any((option) => !seen.contains(option.id)) ?? false) {
      issues.add(_issue(CatalogDraftProblem.missingRetainedOption));
    }
    return List.unmodifiable(issues);
  }

  ModifierDraftPreview? preview() {
    if (validate().isNotEmpty) return null;
    final clean = catalogDraftName(name)!;
    final min = catalogDraftSelectionCount(minSelectText)!;
    final max = catalogDraftSelectionCount(maxSelectText)!;
    final values = List<ModifierOptionSettings>.unmodifiable(
      options.map(
        (option) => ModifierOptionSettings(
          option.id,
          catalogDraftName(option.name)!,
          catalogDraftOptionPrice(option.priceDeltaText)!,
          option.active,
        ),
      ),
    );
    final before = original;
    final changed =
        before == null ||
        clean != before.name ||
        min != before.minSelect ||
        max != before.maxSelect ||
        !_sameOptions(before.options, values);
    return (
      name: clean,
      minSelect: min,
      maxSelect: max,
      options: values,
      changed: changed,
    );
  }

  bool _sameOptions(
    List<ModifierOptionSettings> before,
    List<ModifierOptionSettings> after,
  ) {
    if (before.length != after.length) return false;
    for (var i = 0; i < before.length; i++) {
      final a = before[i];
      final b = after[i];
      if (a.id != b.id ||
          a.name != b.name ||
          a.priceDeltaLak != b.priceDeltaLak ||
          a.active != b.active) {
        return false;
      }
    }
    return true;
  }
}
