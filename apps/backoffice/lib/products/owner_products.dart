import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import 'owner_product_catalog.dart';
import 'owner_product_detail.dart';
import 'owner_product_detail_panel.dart';

enum _StatusFilter { all, yes, no }

class OwnerProducts extends StatefulWidget {
  const OwnerProducts({super.key, required this.reader});

  final OwnerProductReader reader;

  @override
  State<OwnerProducts> createState() => _OwnerProductsState();
}

class _OwnerProductsState extends State<OwnerProducts> {
  final _search = TextEditingController();
  final _cursors = <String?>[null];
  final _categories = <String, String>{};
  ProductPage? _page;
  String? _detailId;
  double? _catalogOffset;
  String? _category, _categoryCursor;
  String _submittedSearch = '';
  ProductSort _sort = ProductSort.id;
  _StatusFilter _archived = _StatusFilter.all;
  _StatusFilter _available = _StatusFilter.all;
  bool _ascending = true;
  bool _failed = false;
  bool _searchInvalid = false;
  bool _categoryLoading = false, _categoryFailed = false;
  int _limit = 25, _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_loadCategories());
  }

  @override
  void dispose() {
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
      _page = null;
      _failed = false;
    });
    try {
      final page = await widget.reader.readProducts(query);
      if (mounted && _generation == generation) setState(() => _page = page);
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
    change();
    _cursors
      ..clear()
      ..add(null);
    unawaited(_load());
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
    if (_page?.next case final cursor?) {
      _cursors.add(cursor);
      unawaited(_load());
    }
  }

  void _previousPage() {
    _cursors.removeLast();
    unawaited(_load());
  }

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
  }) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 210),
    child: DropdownButtonFormField<T>(
      key: ValueKey(label),
      initialValue: current,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      itemHeight: PosLayout.target,
      items: [
        for (final entry in options.entries)
          DropdownMenuItem(
            value: entry.key,
            child: Text(entry.value, overflow: TextOverflow.ellipsis),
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
    _catalogOffset = Scrollable.maybeOf(context)?.position.pixels;
    setState(() => _detailId = id);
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
    setState(() => _detailId = null);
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

  Widget _productName(BuildContext context, ProductRow row) {
    final name = Text(row.name, maxLines: 2, overflow: TextOverflow.ellipsis);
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
        onPressed: () => _openDetails(row.id),
        child: name,
      ),
    );
  }

  Widget _results(BuildContext context, List<ProductRow> rows) => LayoutBuilder(
    builder: (context, size) {
      if (size.maxWidth < PosLayout.expanded || PosCompact.largeText(context)) {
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
                      _productName(context, row),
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
              showCheckboxColumn: false,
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
      return OwnerProductDetailPanel(
        key: ValueKey(id),
        id: id,
        reader: reader,
        close: _closeDetails,
      );
    }
    final page = _page;
    final loading = page == null && !_failed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.tr('ສິນຄ້າ', 'Products', 'สินค้า'),
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: PosCompact.gap),
        _filters(context),
        const SizedBox(height: PosSpace.sm),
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
        else
          _results(context, page.items),
        const SizedBox(height: PosSpace.sm),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: PosSpace.sm,
          runSpacing: PosCompact.gap,
          children: [
            PosButton(
              context.tr('ໜ້າກ່ອນ', 'Previous page', 'หน้าก่อนหน้า'),
              kind: PosButtonKind.secondary,
              onPressed: !loading && _cursors.length > 1 ? _previousPage : null,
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
              onPressed: page?.next == null ? null : _nextPage,
            ),
          ],
        ),
      ],
    );
  }
}
