import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pos_localization/pos_localization.dart';

import 'components.dart';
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
  bool _ascending = true;
  bool _sortPrice = false;
  int _page = 0;
  static const _limit = 4;

  @override
  void dispose() {
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _edit(MenuSample? product) => posBottomSheet<void>(
    context,
    product == null
        ? context.tr('ເພີ່ມສິນຄ້າ', 'Add product', 'เพิ่มสินค้า')
        : context.label(product.name),
    (_) => ProductEditor(product: product),
  );

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final products = menu
        .where(
          (product) =>
              (_group == null || product.group == _group) &&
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
                dataRowMinHeight: 56,
                dataRowMaxHeight: 88,
                horizontalMargin: PosSpace.lg,
                columnSpacing: PosSpace.lg,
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
              Wrap(
                spacing: PosSpace.sm,
                children: [
                  for (final group in MenuGroup.values)
                    ChoiceChip(
                      label: Text(context.label(group.label)),
                      selected: _group == group,
                      onSelected: (_) => setState(() => _group = group),
                    ),
                ],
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
              PosButton(
                context.tr('ກວດກາ', 'Review', 'ตรวจสอบ'),
                onPressed: _preview,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class TicketExamples extends StatefulWidget {
  const TicketExamples({super.key, required this.owner});
  final bool owner;
  @override
  State<TicketExamples> createState() => _TicketExamplesState();
}

class _TicketExamplesState extends State<TicketExamples> {
  final _search = TextEditingController();
  bool _readyOnly = false;
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final records = [
      (
        context.tr('ສາລາ 05', 'Sala 05', 'ศาลา 05'),
        '0125',
        '24',
        130000,
        false,
      ),
      ('VIP', '0126', '08', 85000, true),
      (
        context.tr('ກັບບ້ານ', 'Takeaway', 'กลับบ้าน'),
        '0127',
        '04',
        45000,
        false,
      ),
    ];
    final matches = records
        .where(
          (value) =>
              (!_readyOnly || value.$5) &&
              '${value.$1} ${value.$2}'.toLowerCase().contains(
                _search.text.trim().toLowerCase(),
              ),
        )
        .toList();
    return ListView(
      children: [
        PosSearchBar(
          controller: _search,
          label: context.tr('ຄົ້ນຫາບິນ', 'Search tickets', 'ค้นหาบิล'),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: PosSpace.md),
        Wrap(
          spacing: PosSpace.sm,
          children: [
            FilterChip(
              label: Text(
                context.tr('ພ້ອມເສີບ', 'Ready to serve', 'พร้อมเสิร์ฟ'),
              ),
              selected: _readyOnly,
              onSelected: (value) => setState(() => _readyOnly = value),
            ),
          ],
        ),
        const SizedBox(height: PosSpace.md),
        for (final (name, id, age, total, ready) in matches)
          Padding(
            padding: const EdgeInsets.only(bottom: PosSpace.md),
            child: PosTicketCard(
              name: name,
              id: id,
              age: context.tr('$age ນາທີ', '$age min', '$age นาที'),
              production: PosStatusChip(
                ready
                    ? context.tr('ພ້ອມ', 'Ready', 'พร้อม')
                    : context.tr('ກຳລັງກຽມ', 'Preparing', 'กำลังเตรียม'),
                ready ? PosTone.success : PosTone.info,
              ),
              payment: PosStatusChip(
                '${context.tr('ຍັງບໍ່ຈ່າຍ', 'Unpaid', 'ยังไม่ชำระ')} · ${context.lak(total)}',
                PosTone.warning,
              ),
              onTap: () => posBottomSheet<void>(
                context,
                '$name · #$id',
                (context) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      context.tr('ຮອບອໍເດີ 1', 'Order round 1', 'ออเดอร์รอบ 1'),
                    ),
                    Text(
                      context.lak(total),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: PosSpace.md),
                    ScenarioMenu(
                      items: widget.owner
                          ? ticketExamples
                          : ticketExamples
                                .where((item) => !item.ownerOnly)
                                .toList(),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (matches.isEmpty)
          PosEmptyState(
            context.tr('ບໍ່ພົບບິນ', 'No tickets found', 'ไม่พบบิล'),
            context.tr('ລອງຄົ້ນຊື່ອື່ນ', 'Try another name', 'ลองชื่ออื่น'),
          ),
      ],
    );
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
                  onPressed: () async {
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
                        preparing ? GalleryPage.ready : GalleryPage.preparing,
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

class DashboardExample extends StatefulWidget {
  const DashboardExample({super.key, required this.page});
  final GalleryPage page;
  @override
  State<DashboardExample> createState() => _DashboardExampleState();
}

class _DashboardExampleState extends State<DashboardExample> {
  bool _week = false;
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
                context.lak(_week ? 32500000 : 7500000),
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
              for (final (index, value)
                  in (_week
                          ? [18, 6, 8, 13, 21, 27, 34]
                          : [6, 10, 8, 16, 21, 19, 28])
                      .indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: PosSpace.sm),
                  child: Row(
                    children: [
                      Text(
                        _week ? '${21 + index}/12' : '${10 + index}:00',
                        style: text.bodySmall,
                      ),
                      const SizedBox(width: PosSpace.md),
                      Expanded(
                        child: Semantics(
                          label: context.lak(value * 70000),
                          child: FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: value / 35,
                            child: Container(
                              height: 14,
                              decoration: BoxDecoration(
                                borderRadius: const BorderRadius.all(
                                  PosLayout.r4,
                                ),
                                color: colors.primary.withValues(
                                  alpha: .55 + index * .065,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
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

enum SamplePattern { form, list, pin, approval, sync, payment, print, notice }

class Scenario {
  const Scenario(
    this.id,
    this.lo,
    this.en,
    this.th,
    this.pattern, {
    this.ownerOnly = false,
  });
  final String id, lo, en, th;
  final SamplePattern pattern;
  final bool ownerOnly;
  String title(BuildContext context) => context.tr(lo, en, th);
}

const ticketExamples = [
  Scenario(
    'S07',
    'ແກ້ຊື່ບິນ',
    'Rename ticket',
    'เปลี่ยนชื่อบิล',
    SamplePattern.form,
  ),
  Scenario('S08', 'ລວມບິນ', 'Merge tickets', 'รวมบิล', SamplePattern.list),
  Scenario(
    'S09',
    'ແຍກບິນ',
    'Split ticket',
    'แยกบิล',
    SamplePattern.list,
    ownerOnly: true,
  ),
  Scenario(
    'S10',
    'ຍົກເລີກລາຍການ',
    'Cancel items',
    'ยกเลิกรายการ',
    SamplePattern.approval,
  ),
  Scenario(
    'S11',
    'ລາຍການພ້ອມເສີບ',
    'Ready inbox',
    'รายการพร้อมเสิร์ฟ',
    SamplePattern.list,
  ),
  Scenario(
    'F01',
    'ເບິ່ງໃບແຈ້ງຍອດ',
    'Bill preview',
    'ตัวอย่างใบแจ้งยอด',
    SamplePattern.notice,
  ),
];

const kitchenExamples = [
  Scenario(
    'K04',
    'ຕັ້ງຄ່າໜ້າຄົວ',
    'Kitchen settings',
    'ตั้งค่าหน้าครัว',
    SamplePattern.list,
  ),
];

const staffExamples = [
  Scenario(
    'A01',
    'ຍິນດີຕ້ອນຮັບ',
    'Welcome',
    'ยินดีต้อนรับ',
    SamplePattern.list,
  ),
  Scenario(
    'A02',
    'ເຂົ້າລະບົບເຈົ້າຂອງ',
    'Owner sign-in',
    'เข้าสู่ระบบเจ้าของ',
    SamplePattern.notice,
  ),
  Scenario(
    'A03',
    'ຕັ້ງຄ່າຮ້ານ',
    'Business setup',
    'ตั้งค่าธุรกิจ',
    SamplePattern.form,
  ),
  Scenario(
    'A04',
    'ເປີດໃຊ້ງານ',
    'Device activation',
    'เปิดใช้งานอุปกรณ์',
    SamplePattern.notice,
  ),
  Scenario('A05', 'ລັອກ PIN', 'PIN lock', 'ล็อก PIN', SamplePattern.pin),
  Scenario('A06', 'ເລືອກສາຂາ', 'Select store', 'เลือกสาขา', SamplePattern.list),
  Scenario(
    'S12',
    'ສະຖານະການສົ່ງ',
    'Sync center',
    'ศูนย์การซิงก์',
    SamplePattern.sync,
  ),
];

const financeExamples = [
  Scenario(
    'F02–03',
    'ຊຳລະເງິນ',
    'Checkout and tenders',
    'ชำระเงินและวิธีชำระ',
    SamplePattern.payment,
  ),
  Scenario(
    'F04',
    'ໃບບິນຕົວຢ່າງ',
    'Receipt preview',
    'ตัวอย่างใบเสร็จ',
    SamplePattern.notice,
  ),
  Scenario(
    'F05',
    'ປະຫວັດໃບບິນ',
    'Receipt history',
    'ประวัติใบเสร็จ',
    SamplePattern.list,
  ),
  Scenario(
    'F06',
    'ຄືນເງິນເຕັມຈຳນວນ',
    'Full refund',
    'คืนเงินเต็มจำนวน',
    SamplePattern.approval,
    ownerOnly: true,
  ),
  Scenario('F07', 'ເປີດກະ', 'Open shift', 'เปิดกะ', SamplePattern.form),
  Scenario(
    'F08',
    'ເງິນສົດເຂົ້າອອກ',
    'Cash movement',
    'เงินสดเข้าออก',
    SamplePattern.form,
  ),
  Scenario('F09', 'ປິດກະ', 'Close shift', 'ปิดกะ', SamplePattern.form),
];

const printerExamples = [
  Scenario(
    'P01',
    'ລາຍຊື່ເຄື່ອງພິມ',
    'Printers',
    'เครื่องพิมพ์',
    SamplePattern.print,
  ),
  Scenario(
    'P02',
    'ຕັ້ງຄ່າເຄື່ອງພິມ',
    'Printer setup',
    'ตั้งค่าเครื่องพิมพ์',
    SamplePattern.print,
  ),
  Scenario(
    'P03',
    'ເສັ້ນທາງການພິມ',
    'Print routes',
    'เส้นทางการพิมพ์',
    SamplePattern.list,
  ),
  Scenario('P04', 'ຄິວພິມ', 'Print queue', 'คิวพิมพ์', SamplePattern.print),
];

const ownerExamples = [
  Scenario(
    'O05',
    'ກວດຄຳຂໍອະນຸມັດ',
    'Review approval',
    'ตรวจสอบคำขออนุมัติ',
    SamplePattern.approval,
    ownerOnly: true,
  ),
  Scenario(
    'O03',
    'ສະຖານະການດຳເນີນງານ',
    'Live operations',
    'สถานะการทำงาน',
    SamplePattern.sync,
  ),
  ...financeExamples,
  ...printerExamples,
];

const managementExamples = [
  Scenario(
    'B04',
    'ໝວດ ແລະ ຕົວເລືອກ',
    'Categories and modifiers',
    'หมวดหมู่และตัวเลือก',
    SamplePattern.list,
  ),
  Scenario(
    'B05',
    'ຈຸດກຽມອາຫານ',
    'Station administration',
    'จัดการสถานี',
    SamplePattern.list,
  ),
  Scenario('B06', 'ພະນັກງານ', 'Employees', 'พนักงาน', SamplePattern.list),
  Scenario(
    'B07',
    'ອຸປະກອນ ແລະ ຈຸດຂາຍ',
    'Devices and registers',
    'อุปกรณ์และจุดขาย',
    SamplePattern.list,
  ),
  Scenario(
    'B08',
    'ຈັດການການພິມ',
    'Printer administration',
    'จัดการเครื่องพิมพ์',
    SamplePattern.print,
  ),
  Scenario(
    'B09',
    'ນຳເຂົ້າ ແລະ ສົ່ງອອກ',
    'Import and export',
    'นำเข้าและส่งออก',
    SamplePattern.notice,
  ),
  Scenario(
    'B10',
    'ລາຍງານ ແລະ ທຸລະກຳ',
    'Reports and transactions',
    'รายงานและธุรกรรม',
    SamplePattern.list,
  ),
];

const backOfficeExamples = [
  Scenario(
    'B11',
    'ຕັ້ງຄ່າຮ້ານ',
    'Business settings',
    'ตั้งค่าธุรกิจ',
    SamplePattern.form,
  ),
  Scenario(
    'B12',
    'ກິດຈະກຳ ແລະ ການອະນຸມັດ',
    'Activity and approvals',
    'กิจกรรมและการอนุมัติ',
    SamplePattern.approval,
  ),
  Scenario('B13', 'ໂມດູນ', 'Modules', 'โมดูล', SamplePattern.list),
  Scenario(
    'B14',
    'ຊ່ວຍເຫຼືອ ແລະ ຂໍ້ມູນ',
    'Support and data',
    'ความช่วยเหลือและข้อมูล',
    SamplePattern.notice,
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
  const ScenarioMenu({super.key, required this.items});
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
            onTap: () => showScenario(context, item),
          ),
          if (index < items.length - 1) const Divider(height: 1),
        ],
      ],
    ),
  );
}

Future<void> showScenario(BuildContext context, Scenario item) =>
    posBottomSheet<void>(
      context,
      item.title(context),
      (context) => _ScenarioBody(item),
    );

class _ScenarioBody extends StatefulWidget {
  const _ScenarioBody(this.item);
  final Scenario item;
  @override
  State<_ScenarioBody> createState() => _ScenarioBodyState();
}

class _ScenarioBodyState extends State<_ScenarioBody> {
  bool _locked = false;
  String? _selected;
  final _form = GlobalKey<FormState>();

  @override
  Widget build(BuildContext context) {
    final preview = context.tr(
      'ຕົວຢ່າງເທົ່ານັ້ນ',
      'Preview only',
      'ตัวอย่างเท่านั้น',
    );
    final review = context.tr('ກວດກາ', 'Review', 'ตรวจสอบ');
    final rows = switch (widget.item.id) {
      'A01' => [
        context.tr('ເຈົ້າຂອງ', 'Owner', 'เจ้าของ'),
        context.tr('ພະນັກງານ', 'Employee', 'พนักงาน'),
      ],
      'A06' => [
        context.tr(
          'ວຽງຈັນ · ຮ້ານຫຼັກ',
          'Vientiane · Main store',
          'เวียงจันทน์ · ร้านหลัก',
        ),
      ],
      'K04' => [
        context.tr('ສຽງແຈ້ງເຕືອນ', 'Order sound', 'เสียงแจ้งเตือน'),
        context.tr('ເປີດໜ້າຈໍໄວ້', 'Keep screen awake', 'เปิดหน้าจอค้างไว้'),
      ],
      'F05' => [
        '#R-0041 · ${context.lak(85000)}',
        '#R-0042 · ${context.lak(130000)}',
      ],
      'B04' => [
        context.label(MenuGroup.food.label),
        context.label(MenuGroup.drinks.label),
      ],
      'B05' || 'P03' => [
        context.tr('ຄົວ', 'Kitchen', 'ครัว'),
        context.tr('ບານ້ຳ', 'Bar', 'บาร์'),
        context.tr('ຄາເຟ່', 'Cafe', 'คาเฟ่'),
      ],
      'B06' => [
        context.tr('ນ້ອຍ · ພະນັກງານ', 'Noi · Staff', 'น้อย · พนักงาน'),
        context.tr('ດາວ · ຄົວ', 'Dao · Kitchen', 'ดาว · ครัว'),
      ],
      'B07' => [
        context.tr('ເຄື່ອງ 01', 'Register 01', 'เครื่อง 01'),
        context.tr('ຈໍຄົວ 01', 'Kitchen display 01', 'จอครัว 01'),
      ],
      'B10' => [
        context.tr('ຍອດຂາຍ', 'Sales', 'ยอดขาย'),
        context.tr('ວິທີຊຳລະ', 'Tenders', 'วิธีชำระ'),
      ],
      'B13' => [
        context.tr('ໜ້າຂາຍ', 'POS', 'หน้าขาย'),
        context.tr('ຈໍຄົວ', 'Kitchen Display', 'จอครัว'),
      ],
      _ => [
        context.tr('ສາລາ 05 · #0125', 'Sala 05 · #0125', 'ศาลา 05 · #0125'),
        'VIP · #0126',
      ],
    };
    final fields = switch (widget.item.id) {
      'A03' || 'B11' => [
        context.tr('ຊື່ຮ້ານ', 'Business name', 'ชื่อธุรกิจ'),
        context.tr('ຊື່ສາຂາ', 'Store name', 'ชื่อสาขา'),
        context.tr('ເຂດເວລາ', 'Time zone', 'เขตเวลา'),
      ],
      'S07' => [context.tr('ຊື່ບິນໃໝ່', 'New ticket name', 'ชื่อบิลใหม่')],
      'F07' => [context.tr('ເງິນທອນເປີດກະ', 'Opening float', 'เงินทอนเปิดกะ')],
      'F08' => [
        context.tr('ຈຳນວນເງິນ', 'Amount', 'จำนวนเงิน'),
        context.tr('ເຫດຜົນ', 'Reason', 'เหตุผล'),
      ],
      _ => [context.tr('ເງິນສົດທີ່ນັບໄດ້', 'Counted cash', 'เงินสดที่นับได้')],
    };
    final notice = switch (widget.item.id) {
      'A02' => context.tr(
        'ກວດອີເມວ · ເຂົ້າລະບົບ · ກູ້ບັນຊີ',
        'Verify email · Sign in · Recover account',
        'ยืนยันอีเมล · เข้าสู่ระบบ · กู้บัญชี',
      ),
      'A04' => context.tr(
        'ລະຫັດເຊີນໃຊ້ໄດ້ຄັ້ງດຽວ',
        'One-time device invitation',
        'คำเชิญอุปกรณ์แบบใช้ครั้งเดียว',
      ),
      'F01' =>
        '${context.tr('ຍັງບໍ່ຈ່າຍ', 'Unpaid', 'ยังไม่ชำระ')} · ${context.lak(130000)}',
      'F04' => '#R-0042 · ${context.lak(130000)}',
      'B09' => context.tr(
        'ເລືອກໄຟລ໌ · ຈັບຄູ່ຖັນ · ກວດຂໍ້ມູນ',
        'Choose file · Map columns · Validate rows',
        'เลือกไฟล์ · จับคู่คอลัมน์ · ตรวจสอบข้อมูล',
      ),
      _ => context.tr(
        'ສົ່ງອອກຂໍ້ມູນ · ສະຖານະສຳຮອງ',
        'Data export · Backup status',
        'ส่งออกข้อมูล · สถานะสำรอง',
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(preview, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: PosSpace.md),
        switch (widget.item.pattern) {
          SamplePattern.payment => const PosPaymentSelector(total: 130000),
          SamplePattern.pin => SizedBox(
            width: 260,
            child: PosPinPad(
              rateLimited: _locked,
              onComplete: (_) => setState(() => _locked = true),
            ),
          ),
          SamplePattern.sync => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final status in PosSync.values)
                Padding(
                  padding: const EdgeInsets.only(bottom: PosSpace.md),
                  child: PosSyncIndicator(
                    status,
                    lastUpdated: status == PosSync.stale ? '14:32' : null,
                  ),
                ),
            ],
          ),
          SamplePattern.print => PosPrinterCard(
            name: context.tr(
              'ເຄື່ອງພິມໜ້າຮ້ານ',
              'Counter printer',
              'เครื่องพิมพ์หน้าเคาน์เตอร์',
            ),
            profile: '80 mm',
            route: context.tr('ໃບບິນ', 'Receipt', 'ใบเสร็จ'),
            dispatcher: 'Register 01',
            lastSeen: '14:32',
            status: PosStatusChip(
              context.tr(
                'ລໍກວດໃບພິມ',
                'Check physical output',
                'ตรวจสอบกระดาษที่พิมพ์',
              ),
              PosTone.warning,
            ),
          ),
          SamplePattern.approval => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                context.tr(
                  'ສາລາ 05 · #0125 · ຮອບ 2',
                  'Sala 05 · #0125 · Round 2',
                  'ศาลา 05 · #0125 · รอบ 2',
                ),
              ),
              const SizedBox(height: PosSpace.md),
              PosButton(
                review,
                kind: PosButtonKind.destructive,
                onPressed: () => posConfirmDialog(
                  context,
                  widget.item.title(context),
                  destructive: true,
                ),
              ),
            ],
          ),
          SamplePattern.list => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: PosSpace.sm,
                children: [
                  for (final row in rows)
                    ChoiceChip(
                      label: Text(row),
                      selected: _selected == row,
                      onSelected: (_) => setState(() => _selected = row),
                    ),
                ],
              ),
              const SizedBox(height: PosSpace.md),
              PosButton(
                review,
                onPressed: _selected == null
                    ? null
                    : () => posConfirmDialog(context, _selected!),
              ),
            ],
          ),
          SamplePattern.form => Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final field in fields)
                  Padding(
                    padding: const EdgeInsets.only(bottom: PosSpace.md),
                    child: PosTextField(
                      label: field,
                      validator: (value) => (value ?? '').trim().isEmpty
                          ? context.tr(
                              'ຕ້ອງປ້ອນຂໍ້ມູນ',
                              'Required',
                              'จำเป็นต้องกรอก',
                            )
                          : null,
                    ),
                  ),
                PosButton(
                  review,
                  onPressed: () {
                    if (_form.currentState!.validate()) {
                      posConfirmDialog(context, widget.item.title(context));
                    }
                  },
                ),
              ],
            ),
          ),
          SamplePattern.notice => PosPanel(child: Text(notice)),
        },
      ],
    );
  }
}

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
