import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import '../catalog/owner_catalog_configuration.dart';
import '../stations/owner_station_inventory.dart';
import '../stations/owner_station_routes.dart';
import 'owner_product_basic_draft.dart';
import 'owner_product_catalog.dart';
import 'owner_product_station_draft.dart';

class OwnerProductDraftForm extends StatefulWidget {
  const OwnerProductDraftForm({
    super.key,
    required this.initial,
    required this.currentVersion,
    required this.catalog,
    required this.onChanged,
    required this.close,
    this.modifierGroups,
    this.productId,
    this.discard,
  });

  final ProductBasicDraft initial;
  final int currentVersion;
  final String? productId;
  final OwnerProductReader catalog;
  final OwnerCatalogConfigurationReader? modifierGroups;
  final ValueChanged<ProductBasicDraft> onChanged;
  final VoidCallback close;
  final VoidCallback? discard;

  @override
  State<OwnerProductDraftForm> createState() => _OwnerProductDraftFormState();
}

class _OwnerProductDraftFormState extends State<OwnerProductDraftForm> {
  final _form = GlobalKey<FormState>();
  final _reviewControls = GlobalKey();
  final _categories = <String, ProductCategory>{};
  final _modifierGroups = <String, ModifierGroupSettings>{};
  final _seenModifierCursors = <String>{};
  late final _name = TextEditingController(text: widget.initial.name);
  late final _sku = TextEditingController(text: widget.initial.sku);
  late final _barcode = TextEditingController(text: widget.initial.barcode);
  late final _price = TextEditingController(text: widget.initial.price);
  late String _category = widget.initial.categoryId;
  late List<String> _modifierGroupIds = List<String>.of(
    widget.initial.modifierGroupIds,
  );
  late ProductStationDraft? _station = widget.initial.stationDraft;
  Future<ProductStationInputs?>? _stationInputs;
  String? _next;
  String? _modifierNext;
  int _modifierLimit = 5;
  int _modifierGeneration = 0;
  bool _loading = false, _failed = false, _review = false;
  bool _modifierLoading = false, _modifierFailed = false;
  bool _reviewFailed = false;

  OwnerCatalogConfigurationReader? get _modifierReader =>
      widget.modifierGroups ??
      (widget.catalog is OwnerCatalogConfigurationReader
          ? widget.catalog as OwnerCatalogConfigurationReader
          : null);

  ProductBasicDraft get _draft => ProductBasicDraft(
    version: widget.initial.version,
    name: _name.text,
    sku: _sku.text,
    barcode: _barcode.text,
    price: _price.text,
    categoryId: _category,
    modifierGroupIds: _modifierGroupIds,
    stationDraft: _station,
  );

  @override
  void initState() {
    super.initState();
    unawaited(_readCategories());
    if (_hasStationReaders && _station != null) {
      _stationInputs = _readStationInputs();
    }
    if (_modifierReader != null) {
      unawaited(_readModifierGroups());
    }
  }

  @override
  void dispose() {
    for (final controller in [_name, _sku, _barcode, _price]) {
      controller.dispose();
    }
    super.dispose();
  }

  bool get _hasStationReaders =>
      widget.productId != null &&
      widget.catalog is OwnerStationRoutesReader &&
      widget.catalog is OwnerStationInventoryReader;

  Future<ProductStationInputs?> _readStationInputs() async {
    final routes = widget.catalog as OwnerStationRoutesReader;
    final stations = widget.catalog as OwnerStationInventoryReader;
    try {
      final (configured, inventory) = await (
        routes.readStationRoutes(),
        stations.readStations(),
      ).wait;
      return (routes: configured, stations: inventory);
    } catch (_) {
      return null;
    }
  }

  void _loadStationInputs() {
    final request = _readStationInputs();
    setState(() {
      _stationInputs = request;
    });
  }

  Widget _stationEditor() => OwnerProductStationDraft(
    productId: widget.productId!,
    categoryId: _category,
    request: _stationInputs,
    proposal: _station,
    review: _review,
    load: _loadStationInputs,
    onChanged: (choice) {
      setState(() => _station = choice);
      widget.onChanged(_draft);
    },
  );

  Future<void> _readCategories() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await widget.catalog.readProductCategories(after: _next);
      if (!mounted) return;
      setState(() {
        for (final row in page.items) {
          _categories[row.id] = row;
        }
        _next = page.next;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _readModifierGroups() async {
    final reader = _modifierReader;
    if (reader == null || _modifierLoading) return;
    final generation = ++_modifierGeneration;
    final cursor = _modifierNext;
    final limit = _modifierLimit;
    setState(() {
      _modifierLoading = true;
      _modifierFailed = false;
    });
    try {
      final page = await reader.readCatalogConfiguration(
        CatalogConfigurationKind.modifiers,
        after: cursor,
        limit: limit,
      );
      if (!mounted || _modifierGeneration != generation) return;
      final next = page.next;
      if (next != null && !_seenModifierCursors.add(next)) {
        setState(() {
          _modifierFailed = true;
          _modifierLoading = false;
        });
        return;
      }
      setState(() {
        for (final row in page.items) {
          if (row case final ModifierGroupSettings group) {
            _modifierGroups[group.id] = group;
          }
        }
        _modifierNext = next;
        _modifierLoading = false;
      });
    } catch (_) {
      if (mounted && _modifierGeneration == generation) {
        setState(() {
          _modifierFailed = true;
          _modifierLoading = false;
        });
      }
    }
  }

  Future<void> _restartModifierGroups({required int limit}) async {
    final reader = _modifierReader;
    if (reader == null) return;
    _modifierGeneration++;
    setState(() {
      _modifierLimit = limit;
      _modifierGroups.clear();
      _seenModifierCursors.clear();
      _modifierNext = null;
      _modifierLoading = false;
      _modifierFailed = false;
    });
    await _readModifierGroups();
  }

  void _addModifierGroup(String id) {
    if (_modifierGroupIds.contains(id)) return;
    setState(() {
      _modifierGroupIds = [..._modifierGroupIds, id];
    });
    widget.onChanged(_draft);
  }

  void _removeModifierGroup(String id) {
    if (!_modifierGroupIds.contains(id)) return;
    setState(() {
      _modifierGroupIds = [
        for (final existing in _modifierGroupIds)
          if (existing != id) existing,
      ];
    });
    widget.onChanged(_draft);
  }

  void _moveModifierGroup(int index, int delta) {
    final target = index + delta;
    if (index < 0 ||
        index >= _modifierGroupIds.length ||
        target < 0 ||
        target >= _modifierGroupIds.length) {
      return;
    }
    setState(() {
      final next = List<String>.of(_modifierGroupIds);
      final moved = next.removeAt(index);
      next.insert(target, moved);
      _modifierGroupIds = next;
    });
    widget.onChanged(_draft);
  }

  void _reviewDraft() {
    final valid = _form.currentState!.validate();
    setState(() {
      _review = valid;
      _reviewFailed = !valid;
    });
    if (!valid) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final controls = _reviewControls.currentContext;
        if (controls != null && _reviewFailed) {
          unawaited(Scrollable.ensureVisible(controls, alignment: 1));
        }
      });
    }
  }

  Widget _text(
    BuildContext context,
    String label,
    TextEditingController controller,
    int max, {
    bool optional = false,
  }) => TextFormField(
    controller: controller,
    decoration: InputDecoration(labelText: label),
    onChanged: (_) => widget.onChanged(_draft),
    validator: (value) =>
        ProductBasicDraft.validText(value ?? '', max, optional: optional)
        ? null
        : context.tr(
            'ກວດຄືນຂໍ້ຄວາມ (ສູງສຸດ $max)',
            'Check this field (up to $max characters)',
            'ตรวจสอบข้อมูล (ไม่เกิน $max ตัวอักษร)',
          ),
  );

  String _categoryStatus(BuildContext context) {
    return switch (_categories[_category]?.archived) {
      true => context.tr(
        'ໝວດໝູ່ຖືກເກັບໄວ້',
        'Selected category is archived',
        'หมวดหมู่ที่เลือกถูกเก็บถาวร',
      ),
      false => context.tr(
        'ໝວດໝູ່ຍັງໃຊ້ງານ',
        'Selected category is active',
        'หมวดหมู่ที่เลือกยังใช้งาน',
      ),
      null when _categories.containsKey(_category) => context.tr(
        'ບໍ່ຮູ້ສະຖານະໝວດໝູ່',
        'Selected category status is unavailable',
        'ไม่ทราบสถานะหมวดหมู่ที่เลือก',
      ),
      null when _loading => context.tr(
        'ກຳລັງໂຫຼດໝວດໝູ່',
        'Loading the selected category',
        'กำลังโหลดหมวดหมู่ที่เลือก',
      ),
      null when _failed => context.tr(
        'ໂຫຼດໝວດໝູ່ບໍ່ສຳເລັດ',
        'Selected category could not be loaded',
        'โหลดหมวดหมู่ที่เลือกไม่สำเร็จ',
      ),
      null when _next != null => context.tr(
        'ໂຫຼດໝວດໝູ່ເພີ່ມເພື່ອກວດສອບ',
        'Load more categories to identify the selection',
        'โหลดหมวดหมู่เพิ่มเติมเพื่อตรวจสอบรายการที่เลือก',
      ),
      null => context.tr(
        'ບໍ່ພົບໝວດໝູ່ທີ່ເລືອກ',
        'Selected category was not found',
        'ไม่พบหมวดหมู่ที่เลือก',
      ),
    };
  }

  bool get _hasUnresolvedModifier =>
      _modifierGroupIds.any((id) => !_modifierGroups.containsKey(id));

  String _modifierLabel(BuildContext context, String id) =>
      _modifierGroups[id]?.name ??
      context.tr(
        'ກຸ່ມຕົວເລືອກລໍຖ້າກວດສອບ · $id',
        'Unresolved modifier group · $id',
        'กลุ่มตัวเลือกที่รอตรวจสอบ · $id',
      );

  String _modifierMeta(
    BuildContext context,
    ModifierGroupSettings group,
  ) => context.tr(
    'ເລືອກ ${group.minSelect}–${group.maxSelect} · ${group.options.length} ຕົວເລືອກ',
    'Select ${group.minSelect}–${group.maxSelect} · ${group.options.length} options',
    'เลือก ${group.minSelect}–${group.maxSelect} · ${group.options.length} ตัวเลือก',
  );

  String _modifierSummary(BuildContext context, int count) => count == 0
      ? context.tr(
          'ຍັງບໍ່ໄດ້ເລືອກກຸ່ມຕົວເລືອກ',
          'No modifier groups assigned',
          'ยังไม่ได้เลือกกลุ่มตัวเลือก',
        )
      : context.tr(
          'ເລືອກແລ້ວ $count ກຸ່ມ · ແບບຮ່າງເທົ່ານັ້ນ',
          '$count selected · local draft only',
          'เลือกแล้ว $count กลุ่ม · ฉบับร่างเท่านั้น',
        );

  String _unresolvedModifierStatus(BuildContext context) {
    if (_modifierLoading) {
      return context.tr(
        'ກຳລັງໂຫຼດກຸ່ມຕົວເລືອກທີ່ເລືອກ',
        'Loading selected modifier groups',
        'กำลังโหลดกลุ่มตัวเลือกที่เลือก',
      );
    }
    if (_modifierFailed) {
      return context.tr(
        'ໂຫຼດກຸ່ມຕົວເລືອກທີ່ເລືອກບໍ່ສຳເລັດ',
        'Selected modifier groups could not be loaded',
        'โหลดกลุ่มตัวเลือกที่เลือกไม่สำเร็จ',
      );
    }
    if (_modifierNext != null) {
      return context.tr(
        'ໂຫຼດກຸ່ມຕົວເລືອກເພີ່ມເພື່ອກວດສອບລາຍການທີ່ເລືອກ',
        'Load more modifier groups to identify selected groups',
        'โหลดกลุ่มตัวเลือกเพิ่มเติมเพื่อตรวจสอบรายการที่เลือก',
      );
    }
    return context.tr(
      'ບໍ່ພົບບາງກຸ່ມຕົວເລືອກທີ່ເລືອກ',
      'Some selected modifier groups were not found',
      'ไม่พบบางกลุ่มตัวเลือกที่เลือก',
    );
  }

  Widget _modifierSection(BuildContext context) {
    final available = [
      for (final group in _modifierGroups.values)
        if (!_modifierGroupIds.contains(group.id)) group,
    ];
    return Column(
      key: const ValueKey('product-modifier-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: PosSpace.sm,
      children: [
        Text(
          context.tr('ກຸ່ມຕົວເລືອກ', 'Modifier groups', 'กลุ่มตัวเลือก'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Text(
          _modifierSummary(context, _modifierGroupIds.length),
          key: const ValueKey('product-modifier-summary'),
        ),
        for (var i = 0; i < _modifierGroupIds.length; i++)
          _selectedModifierCard(context, i, _modifierGroupIds[i]),
        if (_hasUnresolvedModifier)
          Text(
            _unresolvedModifierStatus(context),
            key: const ValueKey('product-modifier-unresolved-status'),
          ),
        if (_modifierLoading)
          Semantics(
            liveRegion: true,
            label: context.tr(
              'ກຳລັງໂຫຼດກຸ່ມຕົວເລືອກ',
              'Loading modifier groups',
              'กำลังโหลดกลุ่มตัวเลือก',
            ),
            child: const LinearProgressIndicator(),
          ),
        if (_modifierFailed) ...[
          Text(
            context.tr(
              'ໂຫຼດກຸ່ມຕົວເລືອກບໍ່ສຳເລັດ',
              'Modifier groups could not be loaded',
              'โหลดกลุ่มตัวเลือกไม่สำเร็จ',
            ),
            key: const ValueKey('product-modifiers-error'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          Wrap(
            spacing: PosSpace.sm,
            runSpacing: PosCompact.gap,
            children: [
              PosButton(
                context.tr(
                  'ໂຫຼດກຸ່ມຕົວເລືອກຄືນ',
                  'Retry modifier groups',
                  'โหลดกลุ่มตัวเลือกอีกครั้ง',
                ),
                key: const ValueKey('product-modifiers-retry'),
                kind: PosButtonKind.secondary,
                onPressed: () => unawaited(_readModifierGroups()),
              ),
              if (_modifierLimit > 1)
                PosButton(
                  context.tr(
                    'ເລີ່ມໃໝ່ · 1 ກຸ່ມຕໍ່ໜ້າ',
                    'Restart · 1 group per page',
                    'เริ่มใหม่ · 1 กลุ่มต่อหน้า',
                  ),
                  key: const ValueKey('product-modifiers-retry-single'),
                  kind: PosButtonKind.secondary,
                  onPressed: () => unawaited(_restartModifierGroups(limit: 1)),
                ),
            ],
          ),
        ] else if (!_modifierLoading &&
            _modifierGroups.isEmpty &&
            _modifierNext == null) ...[
          Text(
            context.tr(
              'ຍັງບໍ່ມີກຸ່ມຕົວເລືອກໃນທຸລະກິດນີ້',
              'No modifier groups configured for this business',
              'ยังไม่มีกลุ่มตัวเลือกในธุรกิจนี้',
            ),
            key: const ValueKey('product-modifiers-empty'),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: PosButton(
              context.tr(
                'ໂຫຼດກຸ່ມຕົວເລືອກໃໝ່',
                'Refresh modifier groups',
                'โหลดกลุ่มตัวเลือกใหม่',
              ),
              key: const ValueKey('product-modifiers-refresh'),
              kind: PosButtonKind.secondary,
              onPressed: () =>
                  unawaited(_restartModifierGroups(limit: _modifierLimit)),
            ),
          ),
        ],
        if (available.isNotEmpty) ...[
          Text(
            context.tr(
              'ກຸ່ມຕົວເລືອກທີ່ເພີ່ມໄດ້',
              'Available modifier groups',
              'กลุ่มตัวเลือกที่เพิ่มได้',
            ),
            style: Theme.of(context).textTheme.labelLarge,
          ),
          for (final group in available)
            PosPanel(
              key: ValueKey(('product-modifier-available', group.id)),
              padding: const EdgeInsets.all(PosCompact.panel),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: PosCompact.gap,
                children: [
                  Text(group.name, softWrap: true),
                  Text(_modifierMeta(context, group), softWrap: true),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: PosButton(
                      context.tr('ເພີ່ມກຸ່ມ', 'Add group', 'เพิ่มกลุ่ม'),
                      key: ValueKey(('product-modifier-add', group.id)),
                      kind: PosButtonKind.secondary,
                      onPressed: () => _addModifierGroup(group.id),
                    ),
                  ),
                ],
              ),
            ),
        ] else if (!_modifierLoading &&
            !_modifierFailed &&
            _modifierGroups.isNotEmpty &&
            _modifierNext == null)
          Text(
            context.tr(
              'ເລືອກຄົບທຸກກຸ່ມທີ່ໂຫຼດແລ້ວ',
              'All loaded modifier groups are selected',
              'เลือกครบทุกกลุ่มที่โหลดแล้ว',
            ),
          ),
        if (!_modifierLoading && !_modifierFailed && _modifierNext != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: PosButton(
              context.tr(
                'ກຸ່ມຕົວເລືອກເພີ່ມ',
                'More modifier groups',
                'กลุ่มตัวเลือกเพิ่มเติม',
              ),
              key: const ValueKey('product-modifiers-more'),
              kind: PosButtonKind.secondary,
              onPressed: () => unawaited(_readModifierGroups()),
            ),
          ),
      ],
    );
  }

  Widget _selectedModifierCard(BuildContext context, int index, String id) {
    final group = _modifierGroups[id];
    return PosPanel(
      key: ValueKey(('product-modifier-selected', id)),
      padding: const EdgeInsets.all(PosCompact.panel),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: PosCompact.gap,
        children: [
          Text('${index + 1}. ${_modifierLabel(context, id)}', softWrap: true),
          if (group != null)
            Text(_modifierMeta(context, group), softWrap: true),
          Wrap(
            spacing: PosSpace.sm,
            runSpacing: PosCompact.gap,
            children: [
              if (_modifierGroupIds.length > 1) ...[
                PosButton(
                  context.tr('ຂຶ້ນ', 'Move up', 'เลื่อนขึ้น'),
                  key: ValueKey(('product-modifier-up', id)),
                  kind: PosButtonKind.secondary,
                  onPressed: index == 0
                      ? null
                      : () => _moveModifierGroup(index, -1),
                ),
                PosButton(
                  context.tr('ລົງ', 'Move down', 'เลื่อนลง'),
                  key: ValueKey(('product-modifier-down', id)),
                  kind: PosButtonKind.secondary,
                  onPressed: index == _modifierGroupIds.length - 1
                      ? null
                      : () => _moveModifierGroup(index, 1),
                ),
              ],
              PosButton(
                context.tr('ເອົາອອກ', 'Remove', 'นำออก'),
                key: ValueKey(('product-modifier-remove', id)),
                kind: PosButtonKind.tertiary,
                onPressed: () => _removeModifierGroup(id),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final categories = {
      _category: context.tr(
        'ໝວດໝູ່ລໍຖ້າກວດສອບ',
        'Unresolved category',
        'หมวดหมู่ที่รอตรวจสอบ',
      ),
      for (final category in _categories.values) category.id: category.name,
    };
    final draft = _draft;
    final largeText = PosCompact.largeText(context);
    return PosPanel(
      padding: const EdgeInsets.all(PosCompact.panel),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: PosSpace.sm,
        children: [
          Text(
            context.tr(
              'ຮ່າງແກ້ໄຂສິນຄ້າ',
              'Product edit draft',
              'ฉบับร่างแก้ไขสินค้า',
            ),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          Text(
            context.tr(
              'ຮ່າງນີ້ຢູ່ໃນໜ້ານີ້ເທົ່ານັ້ນ.',
              'This draft stays in this workspace.',
              'ฉบับร่างนี้อยู่ในพื้นที่ทำงานนี้เท่านั้น',
            ),
          ),
          if (widget.currentVersion != widget.initial.version)
            Text(
              context.tr(
                'ສິນຄ້າຖືກປ່ຽນຫຼັງຈາກເລີ່ມຮ່າງ.',
                'The product changed after this draft was started.',
                'สินค้ามีการเปลี่ยนแปลงหลังจากเริ่มฉบับร่างนี้',
              ),
            ),
          if (_review) ...[
            Text(draft.name.trim()),
            Text(draft.normalizedSku),
            Text(draft.barcode.trim().isEmpty ? '—' : draft.barcode.trim()),
            Text(context.lak(draft.wholeLak!)),
            Text(categories[draft.categoryId]!),
            Text(_categoryStatus(context)),
            if (_modifierReader != null) ...[
              Text(
                context.tr('ກຸ່ມຕົວເລືອກ', 'Modifier groups', 'กลุ่มตัวเลือก'),
                style: Theme.of(context).textTheme.labelLarge,
              ),
              Text(
                _modifierSummary(context, draft.modifierGroupIds.length),
                key: const ValueKey('product-review-modifier-summary'),
              ),
              for (var i = 0; i < draft.modifierGroupIds.length; i++)
                Text(
                  '${i + 1}. ${_modifierLabel(context, draft.modifierGroupIds[i])}',
                  softWrap: true,
                ),
              if (_hasUnresolvedModifier)
                Text(_unresolvedModifierStatus(context)),
            ],
            if (_hasStationReaders && _station != null) _stationEditor(),
            PosButton(
              context.tr('ແກ້ໄຂຕໍ່', 'Keep editing', 'แก้ไขต่อ'),
              onPressed: () => setState(() => _review = false),
            ),
          ] else
            Form(
              key: _form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: PosSpace.sm,
                children: [
                  _text(
                    context,
                    context.tr('ຊື່ສິນຄ້າ', 'Product name', 'ชื่อสินค้า'),
                    _name,
                    160,
                  ),
                  _text(context, 'SKU', _sku, 80),
                  _text(
                    context,
                    context.tr('ບາໂຄດ', 'Barcode', 'บาร์โค้ด'),
                    _barcode,
                    80,
                    optional: true,
                  ),
                  TextFormField(
                    controller: _price,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: context.tr(
                        'ລາຄາພື້ນຖານ (ກີບ)',
                        'Shared base price (LAK)',
                        'ราคาพื้นฐาน (กีบ)',
                      ),
                    ),
                    onChanged: (_) => widget.onChanged(_draft),
                    validator: (_) => _draft.wholeLak == null
                        ? context.tr(
                            'ໃສ່ຈຳນວນກີບເຕັມ',
                            'Enter a whole LAK amount',
                            'กรอกจำนวนกีบเป็นจำนวนเต็ม',
                          )
                        : null,
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: _category,
                    isExpanded: true,
                    isDense: !largeText,
                    itemHeight: largeText ? null : PosLayout.target,
                    decoration: InputDecoration(
                      labelText: context.tr('ໝວດໝູ່', 'Category', 'หมวดหมู่'),
                    ),
                    items: [
                      for (final entry in categories.entries)
                        DropdownMenuItem(
                          value: entry.key,
                          child: largeText
                              ? ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minHeight: PosLayout.target,
                                  ),
                                  child: Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    heightFactor: 1,
                                    child: Text(entry.value, softWrap: true),
                                  ),
                                )
                              : Text(
                                  entry.value,
                                  overflow: TextOverflow.ellipsis,
                                ),
                        ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() => _category = value);
                      widget.onChanged(_draft);
                    },
                  ),
                  Text(_categoryStatus(context)),
                  if (_loading)
                    const LinearProgressIndicator()
                  else if (_failed || _next != null)
                    PosButton(
                      _failed
                          ? context.tr(
                              'ໂຫຼດໝວດໝູ່ຄືນ',
                              'Retry categories',
                              'โหลดหมวดหมู่อีกครั้ง',
                            )
                          : context.tr(
                              'ໝວດໝູ່ເພີ່ມ',
                              'More categories',
                              'หมวดหมู่เพิ่มเติม',
                            ),
                      kind: PosButtonKind.secondary,
                      onPressed: () => unawaited(_readCategories()),
                    ),
                  if (_modifierReader != null) _modifierSection(context),
                  if (_hasStationReaders) _stationEditor(),
                  Column(
                    key: _reviewControls,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: PosSpace.sm,
                    children: [
                      if (_reviewFailed)
                        Semantics(
                          key: const ValueKey('product-draft-review-error'),
                          container: true,
                          liveRegion: true,
                          child: Text(
                            context.tr(
                              'ກວດຮ່າງບໍ່ສຳເລັດ. ແກ້ໄຂຊ່ອງທີ່ມີຂໍ້ຜິດພາດ ແລ້ວກວດຮ່າງອີກຄັ້ງ.',
                              'Review could not finish. Correct the highlighted fields and try again.',
                              'ตรวจสอบฉบับร่างไม่สำเร็จ แก้ไขช่องที่มีข้อผิดพลาดแล้วลองอีกครั้ง',
                            ),
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      PosButton(
                        context.tr(
                          'ກວດຮ່າງ',
                          'Review draft',
                          'ตรวจสอบฉบับร่าง',
                        ),
                        onPressed: _reviewDraft,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          PosButton(
            context.tr(
              'ກັບຫາລາຍລະອຽດ',
              'Back to details',
              'กลับไปยังรายละเอียด',
            ),
            kind: PosButtonKind.secondary,
            onPressed: widget.close,
          ),
          if (widget.discard case final discard?)
            PosButton(
              context.tr('ລຶບແບບຮ່າງ', 'Discard draft', 'ทิ้งฉบับร่าง'),
              key: const ValueKey('product-discard-draft'),
              kind: PosButtonKind.secondary,
              onPressed: discard,
            ),
        ],
      ),
    );
  }
}
