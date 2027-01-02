import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import '../auth/owner_gateway.dart';
import '../auth/owner_business_catalog.dart';
import '../catalog/owner_catalog_configuration.dart';
import 'owner_bulk_availability.dart';
import 'owner_product_basic_draft.dart';
import 'owner_product_catalog.dart';
import 'owner_product_detail.dart';
import 'owner_product_detail_panel.dart';
import 'owner_product_draft_form.dart';
import 'owner_product_saved_views.dart';
import 'owner_product_route.dart';
import 'owner_product_page_routes.dart';

enum _StatusFilter { all, yes, no }

class OwnerProducts extends StatefulWidget {
  const OwnerProducts({
    super.key,
    required this.reader,
    this.scope,
    this.branchLabel,
  });

  final OwnerProductReader reader;
  final StoreRef? scope;
  final String? branchLabel;

  @override
  State<OwnerProducts> createState() => _OwnerProductsState();
}

class _OwnerProductsState extends State<OwnerProducts> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'Catalog search');
  final _cursors = <String?>[null];
  final _categories = <String, String>{};
  final _selected = <String, ProductRow>{};
  final _savedViews = <String, ProductSavedView>{};
  bool _showSavedViews = false;
  int _filterRevision = 0;
  ProductPage? _page;
  StoreRef? _loadedPageScope;
  OwnerProductReader? _loadedPageReader;
  String? _detailId;
  ProductSettings? _activeDraft;
  final _drafts = <String, ProductBasicDraft>{};
  int _draftSession = 0;
  double? _catalogOffset;
  String? _category, _categoryCursor;
  String _submittedSearch = '';
  ProductSort _sort = ProductSort.id;
  _StatusFilter _archived = _StatusFilter.all;
  _StatusFilter _available = _StatusFilter.all;
  bool _ascending = true;
  bool _failed = false;
  bool _searchInvalid = false;
  bool _saving = false;
  bool _confirming = false;
  bool? _lastSaveConfirmed;
  bool get _editingLocked => _saving || _confirming;
  bool _categoryLoading = false, _categoryFailed = false;
  int _limit = 25, _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_loadCategories());
  }

  @override
  void didUpdateWidget(OwnerProducts oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope || oldWidget.reader != widget.reader) {
      _savedViews.clear();
      _showSavedViews = false;
      _drafts.clear();
      _detailId = null;
      _activeDraft = null;
      _draftSession++;
    }
  }

  @override
  void dispose() {
    _searchFocus.dispose();
    _search.dispose();
    super.dispose();
  }

  static bool? _flag(_StatusFilter value) => switch (value) {
    _StatusFilter.all => null,
    _StatusFilter.yes => true,
    _StatusFilter.no => false,
  };

  Future<void> _load() async {
    final generation = ++_generation;
    final scope = widget.scope;
    final reader = widget.reader;
    final query = ProductQuery(
      search: _submittedSearch,
      category: _category,
      archived: _flag(_archived),
      available: _flag(_available),
      sort: _sort,
      ascending: _ascending,
      limit: _limit,
      after: _cursors.last,
    );
    setState(() {
      _selected.clear();
      _page = null;
      _loadedPageReader = null;
      _failed = false;
    });
    try {
      final page = await reader.readProducts(query);
      if (mounted && _generation == generation) {
        setState(() {
          _page = page;
          _loadedPageScope = scope;
          _loadedPageReader = reader;
        });
      }
    } catch (_) {
      if (mounted && _generation == generation) setState(() => _failed = true);
    }
  }

  Future<void> _loadCategories() async {
    setState(() {
      _categoryLoading = true;
      _categoryFailed = false;
    });
    try {
      final page = await widget.reader.readProductCategories(
        after: _categoryCursor,
      );
      if (!mounted) return;
      setState(() {
        for (final row in page.items) {
          _categories[row.id] = row.name;
        }
        _categoryCursor = page.next;
        _categoryLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _categoryLoading = false;
        _categoryFailed = true;
      });
    }
  }

  void _change(VoidCallback change) {
    if (_editingLocked) return;
    _lastSaveConfirmed = null;
    change();
    _cursors
      ..clear()
      ..add(null);
    unawaited(_load());
  }

  ProductQuery _appliedView() => ProductQuery(
    search: _submittedSearch,
    category: _category,
    archived: _flag(_archived),
    available: _flag(_available),
    sort: _sort,
    ascending: _ascending,
    limit: _limit,
  );

  static _StatusFilter _statusFilter(bool? value) => switch (value) {
    true => _StatusFilter.yes,
    false => _StatusFilter.no,
    null => _StatusFilter.all,
  };

  void _applyView(ProductQuery query) => _change(() {
    _search.text = query.search;
    _submittedSearch = query.search;
    _searchInvalid = false;
    _category = query.category;
    _archived = _statusFilter(query.archived);
    _available = _statusFilter(query.available);
    _sort = query.sort;
    _ascending = query.ascending;
    _limit = query.limit;
    // Form field state must match the restored query, not the old selection.
    _filterRevision++;
  });

  Future<void> _saveView() async {
    if (_editingLocked || _savedViews.length >= ProductSavedView.maximum) {
      return;
    }
    final scope = widget.scope;
    final reader = widget.reader;
    final query = _appliedView();
    final name = await showDialog<String>(
      context: context,
      builder: (dialog) =>
          ProductSavedViewNameDialog(existing: Set.of(_savedViews.keys)),
    );
    if (!mounted ||
        name == null ||
        _editingLocked ||
        widget.scope != scope ||
        !identical(widget.reader, reader) ||
        _savedViews.length >= ProductSavedView.maximum ||
        !ProductSavedView.validName(name, _savedViews.keys)) {
      return;
    }
    final view = ProductSavedView(name.trim(), query);
    setState(() => _savedViews[ProductSavedView.nameKey(view.name)] = view);
  }

  Widget _savedViewControls(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: PosButton(
          _showSavedViews
              ? context.tr(
                  'ເຊື່ອງຕົວກອງທີ່ເກັບໄວ້',
                  'Hide saved filters',
                  'ซ่อนตัวกรองที่บันทึก',
                )
              : context.tr(
                  'ຕົວກອງທີ່ເກັບໄວ້',
                  'Saved filters',
                  'ตัวกรองที่บันทึก',
                ),
          kind: PosButtonKind.secondary,
          onPressed: _editingLocked
              ? null
              : () => setState(() => _showSavedViews = !_showSavedViews),
        ),
      ),
      if (_showSavedViews)
        PosPanel(
          padding: const EdgeInsets.all(PosCompact.panel),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.tr(
                  'ເກັບໄວ້ສະເພາະໜ້າວຽກນີ້ · ບໍ່ຂ້າມການໂຫຼດໃໝ່',
                  'Current workspace only · not retained after reload',
                  'เฉพาะพื้นที่งานนี้ · ไม่เก็บหลังโหลดใหม่',
                ),
              ),
              Wrap(
                spacing: PosSpace.sm,
                runSpacing: PosCompact.gap,
                children: [
                  PosButton(
                    context.tr(
                      'ເກັບຕົວກອງປັດຈຸບັນ',
                      'Save applied filters',
                      'บันทึกตัวกรองที่ใช้',
                    ),
                    kind: PosButtonKind.secondary,
                    onPressed:
                        _editingLocked ||
                            _savedViews.length >= ProductSavedView.maximum
                        ? null
                        : () => unawaited(_saveView()),
                  ),
                  PosButton(
                    context.tr('ລ້າງຕົວກອງ', 'Reset filters', 'ล้างตัวกรอง'),
                    kind: PosButtonKind.secondary,
                    onPressed: _editingLocked
                        ? null
                        : () => _applyView(const ProductQuery()),
                  ),
                ],
              ),
              if (_savedViews.length >= ProductSavedView.maximum)
                Text(
                  context.tr(
                    'ຄົບ ${ProductSavedView.maximum} ຕົວກອງແລ້ວ',
                    'Limit of ${ProductSavedView.maximum} saved filters reached',
                    'บันทึกครบ ${ProductSavedView.maximum} ตัวกรองแล้ว',
                  ),
                ),
              for (final entry in _savedViews.entries)
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: PosSpace.sm,
                  runSpacing: PosCompact.gap,
                  children: [
                    PosButton(
                      context.tr(
                        'ໃຊ້: ${entry.value.name}',
                        'Apply: ${entry.value.name}',
                        'ใช้: ${entry.value.name}',
                      ),
                      key: ValueKey(('apply-saved-view', entry.key)),
                      kind: PosButtonKind.secondary,
                      onPressed: _editingLocked
                          ? null
                          : () => _applyView(entry.value.query),
                    ),
                    PosButton(
                      context.tr(
                        'ລົບ: ${entry.value.name}',
                        'Remove: ${entry.value.name}',
                        'ลบ: ${entry.value.name}',
                      ),
                      key: ValueKey(('remove-saved-view', entry.key)),
                      kind: PosButtonKind.tertiary,
                      onPressed: _editingLocked
                          ? null
                          : () => setState(() => _savedViews.remove(entry.key)),
                    ),
                  ],
                ),
            ],
          ),
        ),
    ],
  );

  void _focusSearch() {
    if (_editingLocked || _detailId != null || !_searchFocus.canRequestFocus) {
      return;
    }
    _searchFocus.requestFocus();
  }

  void _submitSearch() {
    final search = _search.text.trim();
    if (search.runes.length > 100 ||
        search.runes.any(
          (rune) => rune < 0x20 || (rune >= 0x7f && rune <= 0x9f),
        )) {
      setState(() => _searchInvalid = true);
      return;
    }
    _change(() {
      _searchInvalid = false;
      _submittedSearch = search;
    });
  }

  void _setSort(ProductSort sort, bool ascending) => _change(() {
    _sort = sort;
    _ascending = ascending;
  });

  void _nextPage() {
    if (_editingLocked) return;
    _lastSaveConfirmed = null;
    if (_page?.next case final cursor?) {
      _cursors.add(cursor);
      unawaited(_load());
    }
  }

  void _previousPage() {
    if (_editingLocked) return;
    _lastSaveConfirmed = null;
    _cursors.removeLast();
    unawaited(_load());
  }

  OwnerBulkAvailabilityWriter? get _bulkWriter {
    final reader = widget.reader;
    return widget.scope != null && reader is OwnerBulkAvailabilityWriter
        ? reader as OwnerBulkAvailabilityWriter
        : null;
  }

  OwnerBulkBranchPriceWriter? get _bulkPriceWriter {
    final reader = widget.reader;
    return widget.scope != null && reader is OwnerBulkBranchPriceWriter
        ? reader as OwnerBulkBranchPriceWriter
        : null;
  }

  bool _canSelect(ProductRow row) =>
      _bulkWriter != null &&
      !_editingLocked &&
      !row.archived &&
      row.branchVersion < 9007199254740991 &&
      (_selected.containsKey(row.id) || _selected.length < 50);

  void _toggle(ProductRow row, bool selected) {
    if (!_canSelect(row)) return;
    setState(() {
      _lastSaveConfirmed = null;
      if (selected) {
        _selected[row.id] = row;
      } else {
        _selected.remove(row.id);
      }
    });
  }

  Future<void> _bulkSave(bool available) async {
    final writer = _bulkWriter;
    final scope = widget.scope;
    if (writer == null ||
        scope == null ||
        _selected.isEmpty ||
        _saving ||
        _confirming) {
      return;
    }
    final rows = List<ProductRow>.of(_selected.values);
    var branch = widget.branchLabel ?? scope.storeId;
    final label = available
        ? context.tr('ພ້ອມຂາຍ', 'Available', 'พร้อมขาย')
        : context.tr('ໝົດ', 'Sold out', 'หมด');
    setState(() => _confirming = true);
    try {
      if (widget.branchLabel == null &&
          widget.reader is OwnerStoreProfileReader) {
        try {
          branch = await (widget.reader as OwnerStoreProfileReader)
              .readSelectedStoreName(scope);
        } catch (_) {
          // The existing confirmed ID remains an unambiguous fallback.
        }
      }
      if (!mounted || widget.scope != scope) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(
            dialog.tr(
              'ຢືນຢັນປ່ຽນສະຖານະ',
              'Confirm availability change',
              'ยืนยันเปลี่ยนสถานะ',
            ),
          ),
          content: Text(
            dialog.tr(
              'ປ່ຽນ ${rows.length} ລາຍການເປັນ "$label" ສະເພາະສາຂາ $branch',
              'Set ${rows.length} products to "$label" only for branch $branch.',
              'เปลี่ยน ${rows.length} รายการเป็น "$label" เฉพาะสาขา $branch',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: Text(dialog.tr('ຍົກເລີກ', 'Cancel', 'ยกเลิก')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialog).pop(true),
              child: Text(dialog.tr('ຢືນຢັນ', 'Confirm', 'ยืนยัน')),
            ),
          ],
        ),
      );
      if (!mounted || widget.scope != scope || confirmed != true) return;
      setState(() => _saving = true);
      final command = BulkAvailabilityCommand(
        commandId: newCatalogCommandId(),
        scope: scope,
        rows: rows,
        available: available,
      );
      await _executeBatch(() => writer.saveAvailability(command));
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _confirming = false;
        });
      }
    }
  }

  Future<void> _executeBatch(Future<void> Function() submit) async {
    bool ok;
    try {
      await submit();
      ok = true;
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    setState(() {
      _lastSaveConfirmed = ok;
      _cursors
        ..clear()
        ..add(null);
    });
    // No automatic new command on an unconfirmed result. Reload actual state.
    await _load();
  }

  Future<void> _bulkPrice({required bool resetToBase}) async {
    final writer = _bulkPriceWriter;
    final scope = widget.scope;
    if (writer == null ||
        scope == null ||
        _selected.isEmpty ||
        _editingLocked) {
      return;
    }
    final rows = List<ProductRow>.of(_selected.values);
    var branch = widget.branchLabel ?? scope.storeId;
    int? amount;
    var invalid = false;
    setState(() => _confirming = true);
    try {
      if (widget.branchLabel == null &&
          widget.reader is OwnerStoreProfileReader) {
        try {
          branch = await (widget.reader as OwnerStoreProfileReader)
              .readSelectedStoreName(scope);
        } catch (_) {
          // The confirmed branch ID is the unambiguous fallback.
        }
      }
      if (!mounted || widget.scope != scope) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => StatefulBuilder(
          builder: (dialog, update) => AlertDialog(
            scrollable: true,
            title: Text(
              resetToBase
                  ? dialog.tr(
                      'ໃຊ້ລາຄາພື້ນຖານ',
                      'Use shared base price',
                      'ใช้ราคาพื้นฐาน',
                    )
                  : dialog.tr(
                      'ຕັ້ງລາຄາສາຂາ',
                      'Set branch price',
                      'ตั้งราคาสาขา',
                    ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  dialog.tr(
                    'ປ່ຽນ ${rows.length} ລາຍການ ສະເພາະສາຂາ $branch. ລາຄາພື້ນຖານແລະສະຖານະຄົງເດີມ.',
                    'Change ${rows.length} products only for branch $branch. Shared prices and availability stay unchanged.',
                    'เปลี่ยน ${rows.length} รายการเฉพาะสาขา $branch ราคาพื้นฐานและสถานะไม่เปลี่ยน',
                  ),
                ),
                if (resetToBase)
                  Text(
                    dialog.tr(
                      'ລຶບລາຄາສະເພາະສາຂາ ແລະໃຊ້ລາຄາກາງ.',
                      'Remove branch overrides and use shared base prices.',
                      'ล้างราคาสาขาและใช้ราคาพื้นฐาน',
                    ),
                  )
                else ...[
                  const SizedBox(height: PosSpace.sm),
                  TextField(
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: dialog.tr(
                        'ລາຄາໃໝ່ (ກີບ)',
                        'New price (LAK)',
                        'ราคาใหม่ (กีบ)',
                      ),
                      errorText: invalid
                          ? dialog.tr(
                              'ກະລຸນາໃສ່ຈຳນວນກີບເຕັມທີ່ຖືກຕ້ອງ',
                              'Enter a valid whole kip amount',
                              'กรอกจำนวนกีบเต็มที่ถูกต้อง',
                            )
                          : null,
                    ),
                    onChanged: (text) => update(() {
                      amount = parseBranchPriceLak(text);
                      invalid = text.isNotEmpty && amount == null;
                    }),
                  ),
                  if (amount != null) Text(dialog.lak(amount!)),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialog).pop(false),
                child: Text(dialog.tr('ຍົກເລີກ', 'Cancel', 'ยกเลิก')),
              ),
              FilledButton(
                onPressed: resetToBase || amount != null
                    ? () => Navigator.of(dialog).pop(true)
                    : null,
                child: Text(dialog.tr('ຢືນຢັນ', 'Confirm', 'ยืนยัน')),
              ),
            ],
          ),
        ),
      );
      if (!mounted ||
          widget.scope != scope ||
          confirmed != true ||
          (!resetToBase && amount == null)) {
        return;
      }
      setState(() => _saving = true);
      final command = BulkBranchPriceCommand(
        commandId: newCatalogCommandId(),
        scope: scope,
        rows: rows,
        priceLak: resetToBase ? null : amount,
      );
      await _executeBatch(() => writer.saveBranchPrice(command));
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _confirming = false;
        });
      }
    }
  }

  Widget _bulkActions(BuildContext context) => Wrap(
    spacing: PosSpace.sm,
    runSpacing: PosCompact.gap,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(
        context.tr(
          'ເລືອກ ${_selected.length}/50',
          '${_selected.length}/50 selected',
          'เลือก ${_selected.length}/50',
        ),
      ),
      PosButton(
        context.tr('ຕັ້ງພ້ອມຂາຍ', 'Set available', 'ตั้งพร้อมขาย'),
        onPressed: _editingLocked || _selected.isEmpty
            ? null
            : () => unawaited(_bulkSave(true)),
      ),
      PosButton(
        context.tr('ຕັ້ງໝົດ', 'Set sold out', 'ตั้งหมด'),
        kind: PosButtonKind.secondary,
        onPressed: _editingLocked || _selected.isEmpty
            ? null
            : () => unawaited(_bulkSave(false)),
      ),
      if (_bulkPriceWriter != null) ...[
        PosButton(
          context.tr('ຕັ້ງລາຄາສາຂາ', 'Set branch price', 'ตั้งราคาสาขา'),
          kind: PosButtonKind.secondary,
          onPressed: _editingLocked || _selected.isEmpty
              ? null
              : () => unawaited(_bulkPrice(resetToBase: false)),
        ),
        PosButton(
          context.tr('ໃຊ້ລາຄາກາງ', 'Use base price', 'ใช้ราคาพื้นฐาน'),
          kind: PosButtonKind.secondary,
          onPressed: _editingLocked || _selected.isEmpty
              ? null
              : () => unawaited(_bulkPrice(resetToBase: true)),
        ),
      ],
      if (_saving) const CircularProgressIndicator(),
    ],
  );

  String _sortLabel(BuildContext context, ProductSort value) => switch (value) {
    ProductSort.id => context.tr(
      'ລຳດັບເລີ່ມຕົ້ນ',
      'Default order',
      'ลำดับเริ่มต้น',
    ),
    ProductSort.name => context.tr('ຊື່ສິນຄ້າ', 'Product name', 'ชื่อสินค้า'),
    ProductSort.sku => 'SKU',
    ProductSort.price => context.tr('ລາຄາສາຂາ', 'Branch price', 'ราคาสาขา'),
  };

  Widget _choice<T>({
    required String label,
    required T current,
    required Map<T, String> options,
    required ValueChanged<T> select,
    bool wrapLabels = false,
  }) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: wrapLabels ? double.infinity : 210),
    child: DropdownButtonFormField<T>(
      key: ValueKey((label, _filterRevision)),
      initialValue: current,
      isExpanded: true,
      isDense: !wrapLabels,
      decoration: InputDecoration(labelText: label),
      itemHeight: wrapLabels ? null : PosLayout.target,
      items: [
        for (final entry in options.entries)
          DropdownMenuItem(
            value: entry.key,
            child: wrapLabels
                ? ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: PosLayout.target,
                    ),
                    child: Text(entry.value, softWrap: true),
                  )
                : Text(entry.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (value) {
        if (value != null) select(value);
      },
    ),
  );

  Widget _filters(BuildContext context) {
    final all = context.tr('ທັງໝົດ', 'All', 'ทั้งหมด');
    return PosPanel(
      padding: const EdgeInsets.all(PosCompact.panel),
      child: Wrap(
        spacing: PosSpace.sm,
        runSpacing: PosSpace.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: TextField(
              controller: _search,
              focusNode: _searchFocus,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _submitSearch(),
              onChanged: (_) {
                if (_searchInvalid) setState(() => _searchInvalid = false);
              },
              decoration: InputDecoration(
                labelText: context.tr(
                  'ຊື່, SKU ຫຼື ບາໂຄດ',
                  'Name, SKU or barcode',
                  'ชื่อ SKU หรือบาร์โค้ด',
                ),
                helperText: MediaQuery.sizeOf(context).width >= 640
                    ? context.tr(
                        'ທາງລັດໃນລາຍການ: Ctrl/⌘+K',
                        'List shortcut: Ctrl/⌘+K',
                        'ทางลัดในรายการ: Ctrl/⌘+K',
                      )
                    : null,
                errorText: _searchInvalid
                    ? context.tr(
                        'ໃຊ້ໄດ້ສູງສຸດ 100 ຕົວອັກສອນໃນແຖວດຽວ',
                        'Use up to 100 characters on one line',
                        'ใช้อักขระไม่เกิน 100 ตัวในบรรทัดเดียว',
                      )
                    : null,
              ),
            ),
          ),
          PosButton(
            context.tr('ຄົ້ນຫາ', 'Search', 'ค้นหา'),
            onPressed: _submitSearch,
          ),
          _choice(
            label: context.tr('ໝວດໝູ່', 'Category', 'หมวดหมู่'),
            current: _category ?? '',
            options: {'': all, ..._categories},
            wrapLabels: PosCompact.largeText(context),
            select: (String value) =>
                _change(() => _category = value.isEmpty ? null : value),
          ),
          if (_categoryLoading)
            Text(
              context.tr(
                'ກຳລັງໂຫຼດໝວດໝູ່',
                'Loading categories',
                'กำลังโหลดหมวดหมู่',
              ),
            )
          else if (_categoryFailed || _categoryCursor != null)
            PosButton(
              _categoryFailed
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
              onPressed: () => unawaited(_loadCategories()),
            ),
          _choice(
            label: context.tr(
              'ສະຖານະລາຍການ',
              'Archive status',
              'สถานะการเก็บถาวร',
            ),
            current: _archived,
            options: {
              _StatusFilter.all: all,
              _StatusFilter.no: context.tr('ໃຊ້ງານ', 'Active', 'ใช้งาน'),
              _StatusFilter.yes: context.tr('ເກັບໄວ້', 'Archived', 'เก็บถาวร'),
            },
            select: (_StatusFilter value) => _change(() => _archived = value),
          ),
          _choice(
            label: context.tr('ສະຖານະສາຂາ', 'Branch availability', 'สถานะสาขา'),
            current: _available,
            options: {
              _StatusFilter.all: all,
              _StatusFilter.yes: context.tr('ພ້ອມຂາຍ', 'Available', 'พร้อมขาย'),
              _StatusFilter.no: context.tr('ໝົດ', 'Sold out', 'หมด'),
            },
            select: (_StatusFilter value) => _change(() => _available = value),
          ),
          _choice(
            label: context.tr('ຈັດລຽງ', 'Sort', 'เรียงตาม'),
            current: _sort,
            options: {
              for (final sort in ProductSort.values)
                sort: _sortLabel(context, sort),
            },
            select: (ProductSort value) => _setSort(value, _ascending),
          ),
          _choice(
            label: context.tr('ລຳດັບ', 'Direction', 'ลำดับ'),
            current: _ascending,
            options: {
              true: context.tr('ຂຶ້ນ', 'Ascending', 'น้อยไปมาก'),
              false: context.tr('ລົງ', 'Descending', 'มากไปน้อย'),
            },
            select: (bool value) => _setSort(_sort, value),
          ),
          _choice(
            label: context.tr('ແຖວຕໍ່ໜ້າ', 'Rows per page', 'แถวต่อหน้า'),
            current: _limit,
            options: const {25: '25', 50: '50', 100: '100'},
            select: (int value) => _change(() => _limit = value),
          ),
        ],
      ),
    );
  }

  Widget _archive(BuildContext context, ProductRow row) => PosStatusChip(
    row.archived
        ? context.tr('ເກັບໄວ້', 'Archived', 'เก็บถาวร')
        : context.tr('ໃຊ້ງານ', 'Active', 'ใช้งาน'),
    row.archived ? PosTone.warning : PosTone.info,
  );

  Widget _availability(BuildContext context, ProductRow row) => PosStatusChip(
    row.available
        ? context.tr('ພ້ອມຂາຍ', 'Available', 'พร้อมขาย')
        : context.tr('ໝົດ', 'Sold out', 'หมด'),
    row.available ? PosTone.success : PosTone.warning,
  );

  void _openDetails(String id) {
    if (_editingLocked) return;
    _catalogOffset = Scrollable.maybeOf(context)?.position.pixels;
    setState(() {
      _selected.clear();
      _detailId = id;
      _activeDraft = null;
      _draftSession++;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _detailId == id) {
        unawaited(
          Scrollable.ensureVisible(
            context,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
          ),
        );
      }
    });
  }

  void _closeDetails() {
    final offset = _catalogOffset;
    _catalogOffset = null;
    setState(() {
      _detailId = null;
      _activeDraft = null;
      _draftSession++;
    });
    if (offset == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _detailId != null) return;
      final position = Scrollable.maybeOf(context)?.position;
      if (position != null && position.hasContentDimensions) {
        position.jumpTo(
          offset.clamp(position.minScrollExtent, position.maxScrollExtent),
        );
      }
    });
  }

  void _openDraft(ProductSettings product) {
    if (_editingLocked || _detailId != product.id) return;
    setState(() {
      _activeDraft = product;
      _draftSession++;
    });
  }

  void _closeDraft() {
    if (_editingLocked || _activeDraft == null) return;
    setState(() {
      _activeDraft = null;
      _draftSession++;
    });
  }

  void _updateDraft(
    String id,
    ProductSettings product,
    ProductBasicDraft draft,
  ) {
    if (_editingLocked ||
        _detailId != id ||
        !identical(_activeDraft, product)) {
      return;
    }
    final hadDraft = _drafts.containsKey(id);
    final changed = !draft.matchesProduct(product);
    if (changed) {
      _drafts[id] = draft;
    } else {
      _drafts.remove(id);
    }
    if (hadDraft != changed) {
      setState(() {});
    }
  }

  Future<void> _discardDraft(String id, ProductSettings product) async {
    if (_editingLocked ||
        _detailId != id ||
        !identical(_activeDraft, product) ||
        !_drafts.containsKey(id)) {
      return;
    }
    final scope = widget.scope;
    final reader = widget.reader;
    final session = _draftSession;
    setState(() => _confirming = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(
            dialog.tr('ລຶບແບບຮ່າງ?', 'Discard local draft?', 'ทิ้งฉบับร่าง?'),
          ),
          content: Text(
            dialog.tr(
              'ລຶບສະເພາະແບບຮ່າງນີ້ · ບໍ່ປ່ຽນຂໍ້ມູນໃນເຊີບເວີ',
              'Discard only this local draft. Server data is unchanged.',
              'ทิ้งเฉพาะฉบับร่างนี้ ข้อมูลเซิร์ฟเวอร์ไม่เปลี่ยน',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: Text(dialog.tr('ຍົກເລີກ', 'Cancel', 'ยกเลิก')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialog).pop(true),
              child: Text(
                dialog.tr('ລຶບແບບຮ່າງ', 'Discard draft', 'ทิ้งฉบับร่าง'),
              ),
            ),
          ],
        ),
      );
      if (!mounted ||
          confirmed != true ||
          widget.scope != scope ||
          !identical(widget.reader, reader) ||
          _detailId != id ||
          !identical(_activeDraft, product) ||
          _draftSession != session ||
          !_drafts.containsKey(id) ||
          !TickerMode.getValuesNotifier(context).value.enabled) {
        return;
      }
      setState(() {
        _drafts.remove(id);
        _activeDraft = null;
        _draftSession++;
      });
    } finally {
      if (mounted) {
        setState(() => _confirming = false);
      }
    }
  }

  Widget _productName(
    BuildContext context,
    ProductRow row, {
    bool wrapName = false,
  }) {
    final name = wrapName
        ? Text(row.name, softWrap: true)
        : Text(row.name, maxLines: 2, overflow: TextOverflow.ellipsis);
    if (widget.reader is! OwnerProductDetailReader) return name;
    return Tooltip(
      message: context.tr(
        'ລາຍລະອຽດ · ${row.name}',
        'Details · ${row.name}',
        'รายละเอียด · ${row.name}',
      ),
      child: TextButton(
        style: TextButton.styleFrom(
          alignment: AlignmentDirectional.centerStart,
          padding: EdgeInsets.zero,
          minimumSize: const Size(PosLayout.target, PosLayout.target),
        ),
        onPressed: _editingLocked ? null : () => _openDetails(row.id),
        child: name,
      ),
    );
  }

  Widget _results(BuildContext context, List<ProductRow> rows) => LayoutBuilder(
    builder: (context, size) {
      final largeText = PosCompact.largeText(context);
      if (size.maxWidth < PosLayout.expanded || largeText) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: PosCompact.gap),
                child: PosPanel(
                  key: ValueKey(row.id),
                  padding: const EdgeInsets.all(PosCompact.panel),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_bulkWriter != null)
                        Row(
                          children: [
                            Checkbox(
                              semanticLabel: row.name,
                              value: _selected.containsKey(row.id),
                              onChanged: _canSelect(row)
                                  ? (value) => _toggle(row, value == true)
                                  : null,
                            ),
                            Expanded(
                              child: _productName(
                                context,
                                row,
                                wrapName: largeText,
                              ),
                            ),
                          ],
                        )
                      else
                        _productName(context, row, wrapName: largeText),
                      Text(row.sku),
                      if (row.barcode case final barcode?) Text(barcode),
                      if (_categories[row.category] case final category?)
                        Text(category),
                      Text(context.lak(row.effectivePrice)),
                      Wrap(
                        spacing: PosCompact.gap,
                        runSpacing: PosCompact.gap,
                        children: [
                          _archive(context, row),
                          _availability(context, row),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      }
      return PosPanel(
        padding: EdgeInsets.zero,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: size.maxWidth),
            child: DataTable(
              showCheckboxColumn: _bulkWriter != null,
              onSelectAll: _bulkWriter == null || _editingLocked
                  ? null
                  : (selected) {
                      setState(() {
                        _lastSaveConfirmed = null;
                        _selected.clear();
                        if (selected == true) {
                          for (final row
                              in rows
                                  .where(
                                    (row) =>
                                        !row.archived &&
                                        row.branchVersion < 9007199254740991,
                                  )
                                  .take(50)) {
                            _selected[row.id] = row;
                          }
                        }
                      });
                    },
              dataRowMinHeight: PosCompact.tableRow,
              dataRowMaxHeight: PosCompact.tableRowMax,
              headingRowHeight: PosLayout.target,
              columnSpacing: PosCompact.controlPadding,
              sortColumnIndex: switch (_sort) {
                ProductSort.id => null,
                ProductSort.name => 0,
                ProductSort.sku => 1,
                ProductSort.price => 3,
              },
              sortAscending: _ascending,
              columns: [
                for (final sort in [ProductSort.name, ProductSort.sku])
                  DataColumn(
                    label: Text(_sortLabel(context, sort)),
                    onSort: (_, ascending) => _setSort(sort, ascending),
                  ),
                DataColumn(
                  label: Text(context.tr('ໝວດໝູ່', 'Category', 'หมวดหมู่')),
                ),
                DataColumn(
                  label: Text(_sortLabel(context, ProductSort.price)),
                  numeric: true,
                  onSort: (_, ascending) =>
                      _setSort(ProductSort.price, ascending),
                ),
                DataColumn(
                  label: Text(
                    context.tr(
                      'ສະຖານະລາຍການ',
                      'Archive status',
                      'สถานะการเก็บถาวร',
                    ),
                  ),
                ),
                DataColumn(
                  label: Text(
                    context.tr(
                      'ສະຖານະສາຂາ',
                      'Branch availability',
                      'สถานะสาขา',
                    ),
                  ),
                ),
              ],
              rows: [
                for (final row in rows)
                  DataRow(
                    key: ValueKey(row.id),
                    selected: _selected.containsKey(row.id),
                    onSelectChanged: _canSelect(row)
                        ? (value) => _toggle(row, value == true)
                        : null,
                    cells: [
                      DataCell(
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 240),
                          child: _productName(context, row),
                        ),
                      ),
                      DataCell(Text(row.sku)),
                      DataCell(Text(_categories[row.category] ?? '—')),
                      DataCell(Text(context.lak(row.effectivePrice))),
                      DataCell(_archive(context, row)),
                      DataCell(_availability(context, row)),
                    ],
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    if ((_detailId, widget.reader) case (
      final id?,
      final OwnerProductDetailReader reader,
    )) {
      if (_activeDraft case final product?) {
        final hasDraft = _drafts.containsKey(id);
        return OwnerProductDraftForm(
          key: ValueKey(('draft', id)),
          initial: _drafts[id] ?? ProductBasicDraft.fromProduct(product),
          currentVersion: product.version,
          productId: id,
          catalog: widget.reader,
          modifierGroups: widget.reader is OwnerCatalogConfigurationReader
              ? widget.reader as OwnerCatalogConfigurationReader
              : null,
          onChanged: (draft) => _updateDraft(id, product, draft),
          close: _closeDraft,
          discard: hasDraft && !_editingLocked
              ? () => unawaited(_discardDraft(id, product))
              : null,
        );
      }
      return OwnerProductDetailPanel(
        key: ValueKey(id),
        id: id,
        reader: reader,
        close: _closeDetails,
        openDraft: _openDraft,
      );
    }
    final page = _page;
    final loading = page == null && !_failed;
    // Scope the shortcut to this visible list, not detail/draft/other tabs.
    return CallbackShortcuts(
      bindings: {
        if (!_editingLocked)
          const SingleActivator(LogicalKeyboardKey.keyK, control: true):
              _focusSearch,
        if (!_editingLocked)
          const SingleActivator(LogicalKeyboardKey.keyK, meta: true):
              _focusSearch,
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr('ສິນຄ້າ', 'Products', 'สินค้า'),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: PosCompact.gap),
          IgnorePointer(ignoring: _editingLocked, child: _filters(context)),
          const SizedBox(height: PosSpace.sm),
          _savedViewControls(context),
          const SizedBox(height: PosSpace.sm),
          if (_bulkWriter != null) _bulkActions(context),
          if (_lastSaveConfirmed case final ok?)
            Semantics(
              liveRegion: true,
              child: Text(
                ok
                    ? context.tr(
                        'ບັນທຶກແລ້ວ. ກວດສະຖານະລາຍການທີ່ໂຫຼດຄືນ.',
                        'Saved. Check the refreshed product list.',
                        'บันทึกแล้ว ตรวจสอบรายการที่โหลดใหม่',
                      )
                    : context.tr(
                        'ບໍ່ສາມາດຢືນຢັນຜົນ. ກວດລາຍການທີ່ໂຫຼດຄືນກ່ອນລອງໃໝ່.',
                        'Update not confirmed. Check the refreshed list before trying again.',
                        'ยังยืนยันผลไม่ได้ ตรวจสอบรายการที่โหลดใหม่ก่อนลองอีกครั้ง',
                      ),
              ),
            ),
          if (loading)
            Semantics(
              liveRegion: true,
              label: context.tr(
                'ກຳລັງໂຫຼດສິນຄ້າ',
                'Loading products',
                'กำลังโหลดสินค้า',
              ),
              child: const LinearProgressIndicator(),
            )
          else if (_failed)
            PosErrorState(
              reference: context.tr('ສິນຄ້າ', 'Products', 'สินค้า'),
              retry: () => unawaited(_load()),
            )
          else if (page!.items.isEmpty)
            PosEmptyState(
              context.tr('ບໍ່ພົບສິນຄ້າ', 'No products found', 'ไม่พบสินค้า'),
              context.tr(
                'ປ່ຽນຄຳຄົ້ນ ຫຼື ຕົວກອງ',
                'Change the search or filters.',
                'เปลี่ยนคำค้นหรือตัวกรอง',
              ),
            )
          else ...[
            if (widget.reader
                case final OwnerProductPageRouteReader routeReader)
              if (!_editingLocked &&
                  _loadedPageScope == widget.scope &&
                  identical(_loadedPageReader, widget.reader))
                OwnerProductPageRoutes(
                  key: ValueKey((page, widget.scope, routeReader)),
                  page: page,
                  reader: routeReader,
                ),
            _results(context, page.items),
          ],
          const SizedBox(height: PosSpace.sm),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: PosSpace.sm,
            runSpacing: PosCompact.gap,
            children: [
              PosButton(
                context.tr('ໜ້າກ່ອນ', 'Previous page', 'หน้าก่อนหน้า'),
                kind: PosButtonKind.secondary,
                onPressed: !_editingLocked && !loading && _cursors.length > 1
                    ? _previousPage
                    : null,
              ),
              Text(
                context.tr(
                  'ໜ້າ ${_cursors.length}',
                  'Page ${_cursors.length}',
                  'หน้า ${_cursors.length}',
                ),
              ),
              PosButton(
                context.tr('ໜ້າຕໍ່ໄປ', 'Next page', 'หน้าถัดไป'),
                kind: PosButtonKind.secondary,
                onPressed: _editingLocked || page?.next == null
                    ? null
                    : _nextPage,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
