import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pos_localization/pos_localization.dart';

import 'admin_preview.dart';
import 'auth_preview.dart';
import 'components.dart';
import 'finance_preview.dart';
import 'operations_preview.dart';
import 'preview_widgets.dart';
import 'gallery.dart';
import 'sales.dart';
import 'tokens.dart';

class CatalogExample extends StatefulWidget {
  const CatalogExample({super.key});
  @override
  State<CatalogExample> createState() => _CatalogExampleState();
}

class _CatalogExampleState extends State<CatalogExample> {
  final _search = TextEditingController();
  final _focus = FocusNode();
  final _selection = <String>{};
  MenuGroup? _group;
  MenuStation? _station;
  bool _ascending = true;
  bool _sortPrice = false;
  int _page = 0;
  static const _limit = PosCompact.tablePaging;

  @override
  void dispose() {
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _edit(MenuSample? product) {
    final title = product == null
        ? context.tr('ເພີ່ມສິນຄ້າ', 'Add product', 'เพิ่มสินค้า')
        : context.label(product.name);
    if (MediaQuery.sizeOf(context).width < PosLayout.desktop) {
      posBottomSheet<void>(
        context,
        title,
        (_) => ProductEditor(product: product),
      );
      return;
    }
    final offline = GalleryConnection.offlineOf(context);
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        alignment: Alignment.centerRight,
        insetPadding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 448),
        child: GalleryConnection(
          offline: offline,
          child: SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: PosCompact.panel,
                    ),
                    child: Row(
                      children: [
                        Expanded(child: PreviewHeading(title)),
                        PosIconButton(
                          LucideIcons.x,
                          context.tr(
                            'ປິດຕົວແກ້ໄຂ',
                            'Close product editor',
                            'ปิดตัวแก้ไขสินค้า',
                          ),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(PosCompact.panel),
                      child: ProductEditor(product: product),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final products = menu
        .where(
          (product) =>
              (_group == null || product.group == _group) &&
              (_station == null || product.station == _station) &&
              [
                product.id,
                product.name.lo,
                product.name.en,
                product.name.th,
              ].any((value) => value.toLowerCase().contains(query)),
        )
        .toList();
    products.sort((a, b) {
      final comparison = _sortPrice
          ? a.price.compareTo(b.price)
          : context.label(a.name).compareTo(context.label(b.name));
      return _ascending ? comparison : -comparison;
    });
    final shown = products.skip(_page * _limit).take(_limit).toList();
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true):
            _focus.requestFocus,
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true):
            _focus.requestFocus,
        const SingleActivator(LogicalKeyboardKey.keyN, alt: true): () =>
            _edit(null),
      },
      child: Focus(
        autofocus: true,
        child: ListView(
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: PosSpace.lg,
              runSpacing: PosSpace.md,
              children: [
                SizedBox(
                  width: 306,
                  child: PosSearchBar(
                    controller: _search,
                    focusNode: _focus,
                    label: context.tr(
                      'ຄົ້ນຫາສິນຄ້າ',
                      'Search products',
                      'ค้นหาสินค้า',
                    ),
                    onChanged: (_) => setState(() => _page = 0),
                  ),
                ),
                PosButton(
                  context.tr('ເພີ່ມສິນຄ້າ', 'Add product', 'เพิ่มสินค้า'),
                  icon: LucideIcons.plus,
                  onPressed: () => _edit(null),
                ),
              ],
            ),
            const SizedBox(height: PosSpace.md),
            Wrap(
              spacing: PosSpace.sm,
              runSpacing: PosSpace.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final group in [null, ...MenuGroup.values])
                  ChoiceChip(
                    label: Text(
                      group == null
                          ? context.tr('ທັງໝົດ', 'All', 'ทั้งหมด')
                          : context.label(group.label),
                    ),
                    selected: _group == group,
                    onSelected: (_) => setState(() {
                      _group = group;
                      _page = 0;
                    }),
                  ),
                if (_selection.isNotEmpty)
                  PosButton(
                    context.tr(
                      'ແກ້ໄຂ ${_selection.length} ລາຍການ',
                      'Edit ${_selection.length} selected',
                      'แก้ไข ${_selection.length} รายการ',
                    ),
                    kind: PosButtonKind.secondary,
                    onPressed: () => posConfirmDialog(
                      context,
                      context.tr(
                        'ກວດການແກ້ໄຂກຸ່ມ',
                        'Review bulk edits',
                        'ตรวจสอบการแก้ไขหลายรายการ',
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: PosCompact.gap),
            PreviewChoices(
              label: context.tr(
                'ກອງຕາມຈຸດກຽມ',
                'Filter by station',
                'กรองตามสถานี',
              ),
              options: [
                (null, context.tr('ທຸກຈຸດ', 'All stations', 'ทุกสถานี')),
                for (final station in MenuStation.values)
                  (station, context.label(station.label)),
              ],
              value: _station,
              onChange: (station) => setState(() {
                _station = station;
                _page = 0;
              }),
            ),
            const SizedBox(height: PosSpace.lg),
            if (shown.isEmpty)
              PosEmptyState(
                context.tr(
                  'ບໍ່ພົບສິນຄ້າ',
                  'No matching products',
                  'ไม่พบสินค้าที่ตรงกัน',
                ),
                context.tr(
                  'ປ່ຽນຄຳຄົ້ນ ຫຼື ຕົວກອງ',
                  'Change the search or filter',
                  'เปลี่ยนคำค้นหรือตัวกรอง',
                ),
              )
            else
              PosDataTable(
                rows: shown,
                selection: _selection,
                ascending: _ascending,
                sortPrice: _sortPrice,
                onEdit: _edit,
                onSelect: (id, selected) => setState(() {
                  if (selected) {
                    _selection.add(id);
                  } else {
                    _selection.remove(id);
                  }
                }),
                onSort: (price) => setState(() {
                  _ascending = _sortPrice == price ? !_ascending : true;
                  _sortPrice = price;
                  _page = 0;
                }),
              ),
            const SizedBox(height: PosSpace.md),
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (products.isNotEmpty)
                  Text(
                    '${_page * _limit + 1}–${_page * _limit + shown.length} / ${products.length}',
                  ),
                PosIconButton(
                  LucideIcons.chevronLeft,
                  context.tr('ໜ້າກ່ອນ', 'Previous page', 'หน้าก่อน'),
                  onPressed: _page == 0 ? null : () => setState(() => _page--),
                ),
                PosIconButton(
                  LucideIcons.chevronRight,
                  context.tr('ໜ້າຕໍ່ໄປ', 'Next page', 'หน้าถัดไป'),
                  onPressed: (_page + 1) * _limit >= products.length
                      ? null
                      : () => setState(() => _page++),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class PosDataTable extends StatelessWidget {
  const PosDataTable({
    super.key,
    required this.rows,
    required this.selection,
    required this.ascending,
    required this.sortPrice,
    required this.onEdit,
    required this.onSelect,
    required this.onSort,
  });
  final List<MenuSample> rows;
  final Set<String> selection;
  final bool ascending, sortPrice;
  final ValueChanged<MenuSample> onEdit;
  final void Function(String id, bool selected) onSelect;
  final ValueChanged<bool> onSort;

  @override
  Widget build(BuildContext context) {
    final name = context.tr('ສິນຄ້າ', 'Product', 'สินค้า');
    final price = context.tr('ລາຄາ', 'Price', 'ราคา');
    Widget status(MenuSample row) => PosStatusChip(
      row.soldOut
          ? context.tr('ໝົດ', 'Sold out', 'หมด')
          : context.tr('ພ້ອມຂາຍ', 'Available', 'พร้อมขาย'),
      row.soldOut ? PosTone.warning : PosTone.success,
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        if (bounds.maxWidth < 650 ||
            MediaQuery.textScalerOf(context).scale(16) > 20) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: PosSpace.sm,
                children: [
                  for (final (isPrice, label) in [(false, name), (true, price)])
                    PosButton(
                      label,
                      kind: PosButtonKind.secondary,
                      icon: sortPrice == isPrice
                          ? (ascending
                                ? LucideIcons.arrowUp
                                : LucideIcons.arrowDown)
                          : null,
                      onPressed: () => onSort(isPrice),
                    ),
                ],
              ),
              const SizedBox(height: PosSpace.md),
              for (final row in rows)
                Padding(
                  padding: const EdgeInsets.only(bottom: PosSpace.sm),
                  child: PosPanel(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                          label: context.label(row.name),
                          child: Checkbox(
                            value: selection.contains(row.id),
                            onChanged: (value) =>
                                onSelect(row.id, value ?? false),
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                context.label(row.name),
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              Text('${row.id} · ${context.lak(row.price)}'),
                              Text(context.label(row.station.label)),
                              status(row),
                            ],
                          ),
                        ),
                        PosIconButton(
                          LucideIcons.pencil,
                          '${context.tr('ແກ້ໄຂ', 'Edit', 'แก้ไข')} ${context.label(row.name)}',
                          onPressed: () => onEdit(row),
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
              constraints: BoxConstraints(minWidth: bounds.maxWidth),
              child: DataTable(
                sortColumnIndex: sortPrice ? 2 : 0,
                sortAscending: ascending,
                dataRowMinHeight: PosCompact.tableRow,
                dataRowMaxHeight: PosCompact.tableRowMax,
                headingRowHeight: PosLayout.target,
                horizontalMargin: PosSpace.lg,
                columnSpacing: PosCompact.controlPadding,
                columns: [
                  DataColumn(
                    label: Text(name),
                    onSort: (_, _) => onSort(false),
                  ),
                  const DataColumn(label: Text('SKU')),
                  DataColumn(
                    label: Text(price),
                    numeric: true,
                    onSort: (_, _) => onSort(true),
                  ),
                  DataColumn(
                    label: Text(context.tr('ໝວດ', 'Category', 'หมวดหมู่')),
                  ),
                  DataColumn(
                    label: Text(context.tr('ຈຸດກຽມ', 'Station', 'สถานี')),
                  ),
                  DataColumn(
                    label: Text(context.tr('ສະຖານະ', 'Status', 'สถานะ')),
                  ),
                ],
                rows: [
                  for (final row in rows)
                    DataRow(
                      key: ValueKey(row.id),
                      selected: selection.contains(row.id),
                      onSelectChanged: (value) =>
                          onSelect(row.id, value ?? false),
                      cells: [
                        DataCell(
                          Text(context.label(row.name)),
                          onTap: () => onEdit(row),
                        ),
                        DataCell(Text(row.id)),
                        DataCell(Text(context.lak(row.price))),
                        DataCell(Text(context.label(row.group.label))),
                        DataCell(Text(context.label(row.station.label))),
                        DataCell(status(row)),
                      ],
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class ProductEditor extends StatefulWidget {
  const ProductEditor({super.key, this.product});
  final MenuSample? product;
  @override
  State<ProductEditor> createState() => _ProductEditorState();
}

class _ProductEditorState extends State<ProductEditor> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  late final _sku = TextEditingController(text: widget.product?.id);
  late final _price = TextEditingController(
    text: widget.product?.price.toString(),
  );
  late MenuGroup _group = widget.product?.group ?? MenuGroup.food;
  late bool _soldOut = widget.product?.soldOut ?? false;
  late bool _withModifiers = widget.product?.modifiers ?? false;
  late MenuStation _station = widget.product?.station ?? MenuStation.kitchen;
  late MenuSample _image = widget.product ?? menu.first;
  bool _archived = false;
  bool _initialized = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      if (widget.product case final product?) {
        _name.text = context.label(product.name);
      }
      _initialized = true;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _sku.dispose();
    _price.dispose();
    super.dispose();
  }

  void _preview() {
    if (_form.currentState!.validate()) {
      posConfirmDialog(
        context,
        context.tr('ກວດກາສິນຄ້າ', 'Review product', 'ตรวจสอบสินค้า'),
        mutating: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    String? requiredValue(String? value) => (value ?? '').trim().isEmpty
        ? context.tr('ຕ້ອງປ້ອນຂໍ້ມູນ', 'Required', 'จำเป็นต้องกรอก')
        : null;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): _preview,
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): _preview,
      },
      child: Focus(
        autofocus: true,
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PosTextField(
                label: context.tr('ຊື່ສິນຄ້າ', 'Product name', 'ชื่อสินค้า'),
                controller: _name,
                validator: requiredValue,
              ),
              const SizedBox(height: PosSpace.md),
              PosTextField(
                label: 'SKU',
                controller: _sku,
                validator: requiredValue,
              ),
              const SizedBox(height: PosSpace.md),
              PosTextField(
                label: context.tr('ລາຄາ · ກີບ', 'Price · LAK', 'ราคา · กีบ'),
                controller: _price,
                validator: requiredValue,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(9),
                ],
              ),
              const SizedBox(height: PosSpace.md),
              PreviewChoices(
                label: context.tr('ໝວດສິນຄ້າ', 'Category', 'หมวดหมู่'),
                options: [
                  for (final group in MenuGroup.values)
                    (group, context.label(group.label)),
                ],
                value: _group,
                onChange: (group) => setState(() => _group = group),
              ),
              const SizedBox(height: PosSpace.md),
              PreviewChoices(
                label: context.tr(
                  'ສົ່ງໄປຈຸດກຽມ',
                  'Route to station',
                  'ส่งไปยังสถานี',
                ),
                options: [
                  for (final station in MenuStation.values)
                    (station, context.label(station.label)),
                ],
                value: _station,
                onChange: (station) => setState(() => _station = station),
              ),
              const SizedBox(height: PosSpace.md),
              Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: 126,
                  height: 68,
                  child: ClipRRect(
                    borderRadius: const BorderRadius.all(PosLayout.r8),
                    child: Image.asset(
                      'assets/menu/${_image.photo}.jpg',
                      package: 'pos_design_system',
                      fit: BoxFit.cover,
                      semanticLabel: context.tr(
                        'ຮູບສິນຄ້າຕົວຢ່າງ',
                        'Sample product image',
                        'ภาพสินค้าตัวอย่าง',
                      ),
                    ),
                  ),
                ),
              ),
              PosButton(
                context.tr(
                  'ປ່ຽນຮູບຕົວຢ່າງ',
                  'Change sample image',
                  'เปลี่ยนภาพตัวอย่าง',
                ),
                kind: PosButtonKind.tertiary,
                onPressed: () => setState(() {
                  _image = identical(_image, menu.first) ? menu[1] : menu.first;
                }),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  context.tr(
                    'ໃຊ້ກຸ່ມຕົວເລືອກ',
                    'Attach a modifier group',
                    'เพิ่มกลุ่มตัวเลือก',
                  ),
                ),
                subtitle: Text(
                  context.tr(
                    'ການກຽມ · ເລືອກ 1 ຢ່າງ',
                    'Preparation · choose one',
                    'การเตรียม · เลือกหนึ่งรายการ',
                  ),
                ),
                value: _withModifiers,
                onChanged: (value) => setState(() => _withModifiers = value),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  context.tr(
                    'ສິນຄ້າໝົດ',
                    'Mark sold out',
                    'ทำเครื่องหมายว่าสินค้าหมด',
                  ),
                ),
                value: _soldOut,
                onChanged: (value) => setState(() => _soldOut = value),
              ),
              if (_archived)
                PosStatusChip(
                  context.tr(
                    'ເກັບເຂົ້າຄັງໃນຕົວຢ່າງ',
                    'Archived in preview',
                    'เก็บเข้าคลังในตัวอย่าง',
                  ),
                  PosTone.info,
                ),
              if (widget.product != null && !_archived)
                PreviewApply(
                  context.tr(
                    'ເກັບສິນຄ້າເຂົ້າຄັງ',
                    'Archive product',
                    'เก็บสินค้าเข้าคลัง',
                  ),
                  destructive: true,
                  onPressed: () async {
                    final result = await posConfirmDialog(
                      context,
                      context.tr(
                        'ເກັບສິນຄ້າເຂົ້າຄັງ',
                        'Archive product',
                        'เก็บสินค้าเข้าคลัง',
                      ),
                      destructive: true,
                    );
                    if (mounted && result != null) {
                      setState(() => _archived = true);
                    }
                  },
                ),
              PreviewApply(
                context.tr('ກວດກາ', 'Review', 'ตรวจสอบ'),
                onPressed: _archived ? null : _preview,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum TicketStatus {
  preparing((lo: 'ກຳລັງກຽມ', en: 'Preparing', th: 'กำลังเตรียม'), PosTone.info),
  ready((
    lo: 'ພ້ອມເສີບ',
    en: 'Ready to serve',
    th: 'พร้อมเสิร์ฟ',
  ), PosTone.success),
  waiting((lo: 'ລໍຖ້າ', en: 'Waiting', th: 'รอเตรียม'), PosTone.warning);

  const TicketStatus(this.label, this.tone);
  final PosCopy label;
  final PosTone tone;
}

class TicketExamples extends StatefulWidget {
  const TicketExamples({super.key, required this.owner, this.onAddOrder});
  final bool owner;
  final ValueChanged<String>? onAddOrder;
  @override
  State<TicketExamples> createState() => _TicketExamplesState();
}

class _TicketExamplesState extends State<TicketExamples> {
  final _search = TextEditingController();
  TicketStatus? _filter;
  bool _oldFirst = true;
  bool _grid = false;
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final all = context.tr('ທັງໝົດ', 'All', 'ทั้งหมด');
    final records = [
      (
        context.tr('ສາລາ 05', 'Sala 05', 'ศาลา 05'),
        '0125',
        24,
        130000,
        TicketStatus.preparing,
      ),
      ('VIP', '0126', 8, 85000, TicketStatus.ready),
      (
        context.tr('ກັບບ້ານ', 'Takeaway', 'กลับบ้าน'),
        '0127',
        4,
        45000,
        TicketStatus.waiting,
      ),
    ];
    final matches = (_oldFirst ? records : records.reversed).where(
      (item) =>
          (_filter == null || item.$5 == _filter) &&
          '${item.$1} ${item.$2}'.toLowerCase().contains(
            _search.text.trim().toLowerCase(),
          ),
    );
    return ListView(
      children: [
        PosSearchBar(
          controller: _search,
          label: context.tr('ຄົ້ນຫາບິນ', 'Search tickets', 'ค้นหาบิล'),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: PosSpace.sm),
        PreviewChoices(
          label: context.tr(
            'ສະຖານະການກຽມ',
            'Production status',
            'สถานะการเตรียม',
          ),
          options: [
            (null, all),
            for (final status in TicketStatus.values)
              (status, context.label(status.label)),
          ],
          value: _filter,
          onChange: (status) => setState(() => _filter = status),
        ),
        Wrap(
          spacing: PosSpace.sm,
          children: [
            PosButton(
              _oldFirst
                  ? context.tr('ບິນເກົ່າກ່ອນ', 'Oldest first', 'เก่าที่สุดก่อน')
                  : context.tr('ບິນໃໝ່ກ່ອນ', 'Newest first', 'ใหม่ที่สุดก่อน'),
              kind: PosButtonKind.tertiary,
              icon: LucideIcons.timer,
              onPressed: () => setState(() => _oldFirst = !_oldFirst),
            ),
            PosIconButton(
              _grid ? LucideIcons.list : LucideIcons.layoutGrid,
              _grid
                  ? context.tr('ເບິ່ງແບບລາຍການ', 'List view', 'มุมมองรายการ')
                  : context.tr('ເບິ່ງແບບຕາຕະລາງ', 'Grid view', 'มุมมองตาราง'),
              onPressed: () => setState(() => _grid = !_grid),
            ),
          ],
        ),
        if (matches.isEmpty)
          PosEmptyState(
            context.tr('ບໍ່ພົບບິນ', 'No tickets found', 'ไม่พบบิล'),
            context.tr('ລອງຄົ້ນຊື່ອື່ນ', 'Try another name', 'ลองชื่ออื่น'),
          )
        else
          LayoutBuilder(
            builder: (context, bounds) {
              final columns =
                  _grid &&
                      bounds.maxWidth >= 330 &&
                      MediaQuery.textScalerOf(context).scale(16) <= 21
                  ? 2
                  : 1;
              final width =
                  (bounds.maxWidth - (columns - 1) * PosSpace.sm) / columns;
              return Wrap(
                spacing: PosSpace.sm,
                runSpacing: PosSpace.sm,
                children: [
                  for (final (name, id, age, total, status) in matches)
                    SizedBox(
                      width: width,
                      child: PosTicketCard(
                        name: name,
                        id: id,
                        age: context.tr('$age ນາທີ', '$age min', '$age นาที'),
                        production: PosStatusChip(
                          context.label(status.label),
                          status.tone,
                        ),
                        payment: PosStatusChip(
                          '${context.tr('ຍັງບໍ່ຊຳລະ', 'Unpaid', 'ยังไม่ชำระ')} · ${context.lak(total)}',
                          PosTone.warning,
                        ),
                        onTap: () => posBottomSheet<void>(
                          context,
                          '$name · #$id',
                          (_) => _TicketDetail(
                            id: id,
                            total: total,
                            owner: widget.owner,
                            production: status,
                            onAddOrder: widget.onAddOrder,
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}

class _TicketDetail extends StatelessWidget {
  const _TicketDetail({
    required this.id,
    required this.total,
    required this.owner,
    required this.production,
    this.onAddOrder,
  });
  final String id;
  final int total;
  final bool owner;
  final TicketStatus production;
  final ValueChanged<String>? onAddOrder;

  @override
  Widget build(BuildContext context) {
    final sala = id == '0125';
    return PreviewStack([
      Wrap(
        spacing: PosSpace.sm,
        runSpacing: PosSpace.sm,
        children: [
          PosStatusChip(context.label(production.label), production.tone),
          PosStatusChip(
            context.tr('ຍັງບໍ່ຊຳລະ', 'Unpaid', 'ยังไม่ชำระ'),
            PosTone.warning,
          ),
        ],
      ),
      PreviewValue(
        context.tr('ຍອດບິນ', 'Ticket total', 'ยอดบิล'),
        context.lak(total),
        strong: true,
      ),
      PosPanel(
        child: PreviewStack([
          PreviewHeading(
            context.tr('ຮອບອໍເດີ 1', 'Order round 1', 'ออเดอร์รอบ 1'),
          ),
          PosStatusChip(
            sala
                ? context.tr('ເສີບແລ້ວ', 'Served', 'เสิร์ฟแล้ว')
                : context.label(production.label),
            sala ? PosTone.success : production.tone,
          ),
          PreviewValue(
            '1 × ${context.label(menu[id == '0126' ? 3 : 0].name)}',
            context.lak(id == '0126' ? 85000 : 45000),
          ),
        ]),
      ),
      if (sala)
        PosPanel(
          child: PreviewStack([
            PreviewHeading(
              context.tr('ຮອບອໍເດີ 2', 'Order round 2', 'ออเดอร์รอบ 2'),
            ),
            PosStatusChip(context.label(production.label), production.tone),
            PreviewValue(
              '1 × ${context.label(menu.first.name)}',
              context.lak(45000),
            ),
            PreviewValue(
              context.tr('2 × ນ້ຳໝາກກ້ຽງ', '2 × Orange juice', '2 × น้ำส้ม'),
              context.lak(40000),
            ),
          ]),
        ),
      if (onAddOrder != null)
        PosButton(
          context.tr(
            'ເພີ່ມອໍເດີຫາບິນນີ້',
            'Add order to this ticket',
            'เพิ่มออเดอร์ในบิลนี้',
          ),
          onPressed: () {
            Navigator.pop(context);
            onAddOrder!('#$id');
          },
        ),
      ScenarioMenu(
        items: [
          for (final item in ticketExamples)
            if (owner || !item.ownerOnly) item,
        ],
      ),
    ]);
  }
}

class KitchenExample extends StatelessWidget {
  const KitchenExample({
    super.key,
    required this.page,
    required this.station,
    required this.isActive,
    required this.selectStation,
    required this.advance,
  });
  final GalleryPage page;
  final int station;
  final bool isActive;
  final ValueChanged<int> selectStation;
  final void Function(int, GalleryPage) advance;

  static const _stations = [
    (lo: 'ຄົວ', en: 'Kitchen', th: 'ครัว'),
    (lo: 'ບານ້ຳ', en: 'Bar', th: 'บาร์'),
    (lo: 'ຄາເຟ່', en: 'Cafe', th: 'คาเฟ่'),
  ];
  @override
  Widget build(BuildContext context) {
    final ready = page == GalleryPage.ready;
    final preparing = page == GalleryPage.preparing;
    final name = context.label(menu[[0, 2, 1][station]].name);
    return ListView(
      children: [
        Wrap(
          spacing: PosSpace.sm,
          children: [
            for (final (index, label) in _stations.indexed)
              ChoiceChip(
                label: Text(context.label(label)),
                selected: station == index,
                onSelected: (_) => selectStation(index),
              ),
          ],
        ),
        const SizedBox(height: PosSpace.lg),
        if (!isActive)
          PosEmptyState(
            context.tr('ບໍ່ມີອໍເດີ', 'No orders here', 'ไม่มีออเดอร์'),
            context.tr(
              'ເລືອກຈຸດອື່ນ ຫຼື ກວດສະຖານະອື່ນ',
              'Choose another station or stage',
              'เลือกสถานีหรือสถานะอื่น',
            ),
          )
        else
          PosPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: PosSpace.lg,
                  runSpacing: PosSpace.sm,
                  children: [
                    Text(
                      context.tr(
                        'ສາລາ 05 · #0125',
                        'Sala 05 · #0125',
                        'ศาลา 05 · #0125',
                      ),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    PosStatusChip(
                      context.tr(
                        '04:12 · ຮອບ 2',
                        '04:12 · Round 2',
                        '04:12 · รอบ 2',
                      ),
                      PosTone.warning,
                      icon: LucideIcons.timer,
                    ),
                  ],
                ),
                const SizedBox(height: PosSpace.lg),
                Text(
                  '2 × $name',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (station == 0)
                  Text(context.tr('ບໍ່ເອົາເຜັດ', 'No chili', 'ไม่ใส่พริก')),
                const SizedBox(height: PosSpace.lg),
                PosButton(
                  context.tr(
                    'ເບິ່ງໜ່ວຍອໍເດີ',
                    'View job units',
                    'ดูสินค้าแต่ละหน่วย',
                  ),
                  kind: PosButtonKind.secondary,
                  onPressed: () => posBottomSheet<void>(
                    context,
                    context.tr(
                      'ລາຍລະອຽດຮອບ 2',
                      'Round 2 job detail',
                      'รายละเอียดงานรอบ 2',
                    ),
                    (_) => _KitchenUnits(
                      name,
                      onAdvance: ready
                          ? null
                          : () => advance(
                              station,
                              preparing
                                  ? GalleryPage.ready
                                  : GalleryPage.preparing,
                            ),
                    ),
                  ),
                ),
                PosButton(
                  ready
                      ? context.tr('ເອີ້ນຄືນ', 'Recall', 'เรียกกลับ')
                      : preparing
                      ? context.tr(
                          'ພ້ອມແລ້ວ',
                          'Mark ready',
                          'ทำเครื่องหมายว่าพร้อม',
                        )
                      : context.tr(
                          'ເລີ່ມກຽມ',
                          'Start preparing',
                          'เริ่มเตรียม',
                        ),
                  height: PosLayout.send,
                  onPressed: GalleryConnection.offlineOf(context)
                      ? null
                      : () async {
                          if (ready &&
                              await posConfirmDialog(
                                    context,
                                    context.tr(
                                      'ເຫດຜົນທີ່ເອີ້ນຄືນ',
                                      'Recall reason',
                                      'เหตุผลที่เรียกกลับ',
                                    ),
                                    destructive: true,
                                  ) ==
                                  null) {
                            return;
                          }
                          if (context.mounted) {
                            advance(
                              station,
                              preparing
                                  ? GalleryPage.ready
                                  : GalleryPage.preparing,
                            );
                          }
                        },
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _KitchenUnits extends StatefulWidget {
  const _KitchenUnits(this.item, {this.onAdvance});
  final String item;
  final VoidCallback? onAdvance;
  @override
  State<_KitchenUnits> createState() => _KitchenUnitsState();
}

class _KitchenUnitsState extends State<_KitchenUnits> {
  final _selected = <int>{};
  final _reviewed = <int>{};
  @override
  Widget build(BuildContext context) => PreviewStack([
    PreviewValue('Sala 05 · #0125', '04:12'),
    for (var index = 1; index <= 2; index++)
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        value: _selected.contains(index),
        title: Text('${widget.item} · #$index'),
        subtitle: _reviewed.contains(index)
            ? Text(context.tr('ກວດແລ້ວ', 'Reviewed', 'ตรวจสอบแล้ว'))
            : null,
        onChanged: _reviewed.contains(index)
            ? null
            : (v) => setState(() {
                if (v ?? false) {
                  _selected.add(index);
                } else {
                  _selected.remove(index);
                }
              }),
      ),
    PosStatusChip(
      '${widget.item} · #3 · ${context.tr('ຍົກເລີກແລ້ວ', 'Cancelled', 'ยกเลิกแล้ว')}',
      PosTone.danger,
    ),
    if (widget.onAdvance != null)
      PreviewApply(
        context.tr(
          'ກວດໜ່ວຍທີ່ເລືອກ',
          'Review selected units',
          'ตรวจสอบหน่วยที่เลือก',
        ),
        onPressed: _selected.isEmpty
            ? null
            : () {
                setState(() {
                  _reviewed.addAll(_selected);
                  _selected.clear();
                });
                if (_reviewed.length == 2) {
                  Navigator.pop(context);
                  widget.onAdvance!();
                }
              },
      ),
  ]);
}

class DashboardExample extends StatefulWidget {
  const DashboardExample({super.key});
  @override
  State<DashboardExample> createState() => _DashboardExampleState();
}

class _DashboardExampleState extends State<DashboardExample> {
  bool _week = false;
  bool _pakse = false;
  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    return ListView(
      children: [
        Wrap(
          spacing: PosSpace.sm,
          children: [
            ChoiceChip(
              label: Text(context.tr('ວຽງຈັນ', 'Vientiane', 'เวียงจันทน์')),
              selected: !_pakse,
              onSelected: (_) => setState(() => _pakse = false),
            ),
            ChoiceChip(
              label: Text(context.tr('ປາກເຊ', 'Pakse', 'ปากเซ')),
              selected: _pakse,
              onSelected: (_) => setState(() => _pakse = true),
            ),
            ChoiceChip(
              label: Text(context.tr('ມື້ນີ້', 'Today', 'วันนี้')),
              selected: !_week,
              onSelected: (_) => setState(() => _week = false),
            ),
            ChoiceChip(
              label: Text(context.tr('7 ມື້', '7 days', '7 วัน')),
              selected: _week,
              onSelected: (_) => setState(() => _week = true),
            ),
          ],
        ),
        const SizedBox(height: PosSpace.md),
        LayoutBuilder(
          builder: (context, bounds) {
            final columns = bounds.maxWidth >= 740
                ? 4
                : bounds.maxWidth >= 440
                ? 2
                : 1;
            final width =
                (bounds.maxWidth - (columns - 1) * PosSpace.md) / columns;
            final kpis = [
              (
                context.tr('ຍອດຂາຍສຸດທິ', 'Net sales', 'ยอดขายสุทธิ'),
                context.lak((_week ? 32500000 : 7500000) ~/ (_pakse ? 2 : 1)),
                LucideIcons.chartNoAxesColumn,
              ),
              (
                context.tr('ບິນເປີດ', 'Open tickets', 'บิลเปิด'),
                '5',
                LucideIcons.ticket,
              ),
              (
                context.tr('ລໍອະນຸມັດ', 'Approvals', 'รออนุมัติ'),
                '2',
                LucideIcons.clipboardCheck,
              ),
              (
                context.tr('ຈຸດກຽມອາຫານ', 'Stations', 'สถานี'),
                '3',
                LucideIcons.chefHat,
              ),
            ];
            return Wrap(
              spacing: PosSpace.md,
              runSpacing: PosSpace.md,
              children: [
                for (final (label, amount, icon) in kpis)
                  SizedBox(
                    width: width,
                    child: PosPanel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(icon, color: colors.primary, size: 21),
                          const SizedBox(height: PosSpace.md),
                          Text(label, style: text.labelLarge),
                          Text(amount, style: text.titleLarge),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: PosSpace.lg),
        PosPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.tr('ແນວໂນ້ມຍອດຂາຍ', 'Sales trend', 'แนวโน้มยอดขาย'),
                style: text.titleLarge,
              ),
              const SizedBox(height: PosSpace.lg),
              SampleBars(
                values: [
                  for (final (i, value)
                      in (_week
                              ? [18, 6, 8, 13, 21, 27, 34]
                              : [6, 10, 8, 16, 21, 19, 28])
                          .indexed)
                    (_week ? '${21 + i}/12' : '${10 + i}:00', value * 70000),
                ],
                scale: _pakse ? 1225000 : 2450000,
              ),
            ],
          ),
        ),
        const SizedBox(height: PosSpace.lg),
        const OperationsExample(owner: true, inline: true),
      ],
    );
  }
}

class OperationsExample extends StatelessWidget {
  const OperationsExample({
    super.key,
    required this.owner,
    this.inline = false,
  });
  final bool owner, inline;
  @override
  Widget build(BuildContext context) {
    final children = [
      Semantics(
        header: true,
        child: Text(
          context.tr('ຕ້ອງກວດຄືນ', 'Needs attention', 'ต้องตรวจสอบ'),
          style: Theme.of(context).textTheme.titleLarge,
        ),
      ),
      const SizedBox(height: PosSpace.md),
      PosPrinterCard(
        name: context.tr(
          'ເຄື່ອງພິມໜ້າຮ້ານ',
          'Counter printer',
          'เครื่องพิมพ์หน้าเคาน์เตอร์',
        ),
        profile: '80 mm',
        route: context.tr('ໃບບິນ', 'Receipt route', 'เส้นทางใบเสร็จ'),
        dispatcher: context.tr('ເຄື່ອງ 01', 'Register 01', 'เครื่อง 01'),
        lastSeen: '14:32',
        status: PosStatusChip(
          context.tr(
            'ຜົນການພິມບໍ່ແນ່ນອນ',
            'Print outcome unknown',
            'ไม่ทราบผลการพิมพ์',
          ),
          PosTone.warning,
        ),
        onReview: owner
            ? () => showScenario(context, printerExamples.last)
            : null,
      ),
      const SizedBox(height: PosSpace.md),
      if (owner) ScenarioMenu(items: [ownerExamples.first, ...printerExamples]),
    ];
    return inline
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          )
        : ListView(children: children);
  }
}

class Scenario {
  const Scenario(this.id, this.lo, this.en, this.th, {this.ownerOnly = false});
  final String id, lo, en, th;
  final bool ownerOnly;
  String title(BuildContext context) => context.tr(lo, en, th);
}

const ticketExamples = [
  Scenario('S07', 'ແກ້ຊື່ບິນ', 'Rename ticket', 'เปลี่ยนชื่อบิล'),
  Scenario('S08', 'ລວມບິນ', 'Merge tickets', 'รวมบิล'),
  Scenario('S09', 'ແຍກບິນ', 'Split ticket', 'แยกบิล', ownerOnly: true),
  Scenario('S10', 'ຍົກເລີກລາຍການ', 'Cancel items', 'ยกเลิกรายการ'),
  Scenario('S11', 'ລາຍການພ້ອມເສີບ', 'Ready inbox', 'รายการพร้อมเสิร์ฟ'),
  Scenario('F01', 'ເບິ່ງໃບແຈ້ງຍອດ', 'Bill preview', 'ตัวอย่างใบแจ้งยอด'),
];

const kitchenExamples = [
  Scenario('K04', 'ຕັ້ງຄ່າໜ້າຄົວ', 'Kitchen settings', 'ตั้งค่าหน้าครัว'),
];

const staffExamples = [
  Scenario('A01', 'ຍິນດີຕ້ອນຮັບ', 'Welcome', 'ยินดีต้อนรับ'),
  Scenario('A02', 'ເຂົ້າລະບົບເຈົ້າຂອງ', 'Owner sign-in', 'เข้าสู่ระบบเจ้าของ'),
  Scenario('A03', 'ຕັ້ງຄ່າຮ້ານ', 'Business setup', 'ตั้งค่าธุรกิจ'),
  Scenario('A04', 'ເປີດໃຊ້ງານ', 'Device activation', 'เปิดใช้งานอุปกรณ์'),
  Scenario('A05', 'ລັອກ PIN', 'PIN lock', 'ล็อก PIN'),
  Scenario('A06', 'ເລືອກສາຂາ', 'Select store', 'เลือกสาขา'),
  Scenario('S12', 'ສະຖານະການສົ່ງ', 'Sync center', 'ศูนย์การซิงก์'),
];

const financeExamples = [
  Scenario('F02–03', 'ຊຳລະເງິນ', 'Checkout and tenders', 'ชำระเงินและวิธีชำระ'),
  Scenario('F04', 'ໃບບິນຕົວຢ່າງ', 'Receipt preview', 'ตัวอย่างใบเสร็จ'),
  Scenario('F05', 'ປະຫວັດໃບບິນ', 'Receipt history', 'ประวัติใบเสร็จ'),
  Scenario(
    'F06',
    'ຄືນເງິນເຕັມຈຳນວນ',
    'Full refund',
    'คืนเงินเต็มจำนวน',
    ownerOnly: true,
  ),
  Scenario('F07', 'ເປີດກະ', 'Open shift', 'เปิดกะ'),
  Scenario('F08', 'ເງິນສົດເຂົ້າອອກ', 'Cash movement', 'เงินสดเข้าออก'),
  Scenario('F09', 'ປິດກະ', 'Close shift', 'ปิดกะ'),
];

const printerExamples = [
  Scenario('P01', 'ລາຍຊື່ເຄື່ອງພິມ', 'Printers', 'เครื่องพิมพ์'),
  Scenario('P02', 'ຕັ້ງຄ່າເຄື່ອງພິມ', 'Printer setup', 'ตั้งค่าเครื่องพิมพ์'),
  Scenario('P03', 'ເສັ້ນທາງການພິມ', 'Print routes', 'เส้นทางการพิมพ์'),
  Scenario('P04', 'ຄິວພິມ', 'Print queue', 'คิวพิมพ์'),
];

const ownerExamples = [
  Scenario(
    'O05',
    'ກວດຄຳຂໍອະນຸມັດ',
    'Review approval',
    'ตรวจสอบคำขออนุมัติ',
    ownerOnly: true,
  ),
  Scenario('O03', 'ສະຖານະການດຳເນີນງານ', 'Live operations', 'สถานะการทำงาน'),
  ...financeExamples,
  ...printerExamples,
];

const managementExamples = [
  Scenario(
    'B04',
    'ໝວດ ແລະ ຕົວເລືອກ',
    'Categories and modifiers',
    'หมวดหมู่และตัวเลือก',
  ),
  Scenario('B05', 'ຈຸດກຽມອາຫານ', 'Station administration', 'จัดการสถานี'),
  Scenario('B06', 'ພະນັກງານ', 'Employees', 'พนักงาน'),
  Scenario(
    'B07',
    'ອຸປະກອນ ແລະ ຈຸດຂາຍ',
    'Devices and registers',
    'อุปกรณ์และจุดขาย',
  ),
  Scenario(
    'B08',
    'ຈັດການການພິມ',
    'Printer administration',
    'จัดการเครื่องพิมพ์',
  ),
  Scenario(
    'B09',
    'ນຳເຂົ້າ ແລະ ສົ່ງອອກ',
    'Import and export',
    'นำเข้าและส่งออก',
  ),
  Scenario(
    'B10',
    'ລາຍງານ ແລະ ທຸລະກຳ',
    'Reports and transactions',
    'รายงานและธุรกรรม',
  ),
];

const backOfficeExamples = [
  Scenario('B11', 'ຕັ້ງຄ່າຮ້ານ', 'Business settings', 'ตั้งค่าธุรกิจ'),
  Scenario(
    'B12',
    'ກິດຈະກຳ ແລະ ການອະນຸມັດ',
    'Activity and approvals',
    'กิจกรรมและการอนุมัติ',
  ),
  Scenario('B13', 'ໂມດູນ', 'Modules', 'โมดูล'),
  Scenario(
    'B14',
    'ຊ່ວຍເຫຼືອ ແລະ ຂໍ້ມູນ',
    'Support and data',
    'ความช่วยเหลือและข้อมูล',
  ),
];

class ScenarioList extends StatelessWidget {
  const ScenarioList({super.key, required this.items});
  final List<Scenario> items;
  @override
  Widget build(BuildContext context) =>
      ListView(children: [ScenarioMenu(items: items)]);
}

class ScenarioMenu extends StatelessWidget {
  const ScenarioMenu({super.key, required this.items, this.onLocale});
  final ValueChanged<Locale>? onLocale;
  final List<Scenario> items;

  @override
  Widget build(BuildContext context) => PosPanel(
    padding: EdgeInsets.zero,
    child: Column(
      children: [
        for (final (index, item) in items.indexed) ...[
          ListTile(
            title: Text(item.title(context)),
            minTileHeight: PosLayout.target,
            trailing: const Icon(LucideIcons.chevronRight, size: 18),
            onTap: () => showScenario(context, item, onLocale: onLocale),
          ),
          if (index < items.length - 1) const Divider(height: 1),
        ],
      ],
    ),
  );
}

Future<void> showScenario(
  BuildContext context,
  Scenario item, {
  ValueChanged<Locale>? onLocale,
}) => posBottomSheet<void>(
  context,
  item.title(context),
  (_) => PreviewStack([
    Text(context.label(previewOnly)),
    switch (item.id) {
      'A01' => PreviewStack([
        const PreviewHeading('Kanghan Valley'),
        if (onLocale != null)
          PreviewChoices(
            label: context.tr('ພາສາ', 'Language', 'ภาษา'),
            options: const [('lo', 'ລາວ'), ('en', 'English'), ('th', 'ไทย')],
            value: Localizations.localeOf(context).languageCode,
            onChange: (value) => onLocale(Locale(value)),
          ),
        for (final (index, label) in [
          (
            1,
            context.tr(
              'ເຂົ້າໃຊ້ສຳລັບເຈົ້າຂອງ',
              'Owner entry',
              'เข้าใช้งานสำหรับเจ้าของ',
            ),
          ),
          (
            3,
            context.tr(
              'ເຂົ້າໃຊ້ສຳລັບພະນັກງານ',
              'Employee entry',
              'เข้าใช้งานสำหรับพนักงาน',
            ),
          ),
        ])
          PosButton(
            label,
            onPressed: () => showScenario(context, staffExamples[index]),
          ),
      ]),
      'A02' => const OwnerAuthPreview(),
      'A04' => const ActivationPreview(),
      'A05' => const PinPreview(),
      'S07' ||
      'S08' ||
      'S09' ||
      'S10' ||
      'S11' ||
      'S12' => TicketWorkflowPreview(item.id),
      'F05' => const ReceiptHistoryPreview(
        granted: true,
        owner: true,
        embedded: true,
      ),
      'F01' ||
      'F02–03' ||
      'F04' ||
      'F06' ||
      'F07' ||
      'F08' ||
      'F09' => FinancePreview(item.id),
      'P01' ||
      'P02' ||
      'P03' ||
      'P04' ||
      'B08' => PrinterWorkflowPreview(item.id),
      'O05' => const ApprovalsPreview(embedded: true),
      'B09' => const ImportPreview(),
      'B10' => const ReportsPreview(transactions: true),
      _ => AdminDetailsPreview(item.id),
    },
  ]),
);

class ComponentExamples extends StatefulWidget {
  const ComponentExamples({super.key});
  @override
  State<ComponentExamples> createState() => _ComponentExamplesState();
}

class _ComponentExamplesState extends State<ComponentExamples> {
  bool _busy = false;
  @override
  Widget build(BuildContext context) => PosPanel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.tr('ອົງປະກອບ', 'Components', 'คอมโพเนนต์'),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: PosSpace.md),
        Wrap(
          spacing: PosSpace.sm,
          runSpacing: PosSpace.sm,
          children: [
            PosIconButton(
              LucideIcons.refreshCw,
              context.tr('ໂຫຼດຕົວຢ່າງຄືນ', 'Refresh sample', 'รีเฟรชตัวอย่าง'),
              kind: PosButtonKind.secondary,
              busy: _busy,
              onPressed: () async {
                setState(() => _busy = true);
                await Future<void>.delayed(const Duration(milliseconds: 600));
                if (mounted) setState(() => _busy = false);
              },
            ),
            PosIconButton(
              LucideIcons.trash2,
              context.tr('ລຶບໃນຕົວຢ່າງ', 'Delete sample', 'ลบตัวอย่าง'),
              kind: PosButtonKind.destructive,
              onPressed: () => posConfirmDialog(
                context,
                context.tr('ລຶບໃນຕົວຢ່າງ', 'Delete sample', 'ลบตัวอย่าง'),
                destructive: true,
              ),
            ),
            PosButton(
              context.tr('ຫຼັກ', 'Primary', 'ปุ่มหลัก'),
              busy: _busy,
              onPressed: () async {
                setState(() => _busy = true);
                await Future<void>.delayed(const Duration(milliseconds: 800));
                if (mounted) setState(() => _busy = false);
              },
            ),
            PosButton(
              context.tr('ຮອງ', 'Secondary', 'ปุ่มรอง'),
              kind: PosButtonKind.secondary,
              onPressed: () => posConfirmDialog(
                context,
                context.tr('ກວດກາ', 'Review', 'ตรวจสอบ'),
              ),
            ),
            PosButton(
              context.tr('ເບິ່ງລາຍລະອຽດ', 'Details', 'รายละเอียด'),
              kind: PosButtonKind.tertiary,
              onPressed: () => posBottomSheet<void>(
                context,
                context.tr('ສະຖານະ', 'Status', 'สถานะ'),
                (_) => const PosSyncIndicator(PosSync.pending),
              ),
            ),
            PosButton(
              context.tr('ລຶບຕົວຢ່າງ', 'Remove sample', 'ลบตัวอย่าง'),
              kind: PosButtonKind.destructive,
              onPressed: () => posConfirmDialog(
                context,
                context.tr('ລຶບຕົວຢ່າງ', 'Remove sample', 'ลบตัวอย่าง'),
                destructive: true,
              ),
            ),
            PosButton(context.tr('ໃຊ້ບໍ່ໄດ້', 'Disabled', 'ใช้งานไม่ได้')),
          ],
        ),
        const SizedBox(height: PosSpace.lg),
        Wrap(
          spacing: PosSpace.sm,
          runSpacing: PosSpace.sm,
          children: [
            for (final status in PosSync.values) PosSyncIndicator(status),
          ],
        ),
      ],
    ),
  );
}
