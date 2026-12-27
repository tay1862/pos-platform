import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pos_localization/pos_localization.dart';

import 'components.dart';
import 'tokens.dart';

enum MenuGroup {
  food((lo: 'ອາຫານ', en: 'Food', th: 'อาหาร')),
  drinks((lo: 'ເຄື່ອງດື່ມ', en: 'Drinks', th: 'เครื่องดื่ม'));

  const MenuGroup(this.label);
  final PosCopy label;
}

class MenuSample {
  const MenuSample(
    this.id,
    this.name,
    this.price,
    this.group, {
    this.soldOut = false,
    this.modifiers = false,
  });
  final String id;
  final PosCopy name;
  final int price;
  final MenuGroup group;
  final bool soldOut, modifiers;
}

const menu = [
  MenuSample(
    'FD01',
    (lo: 'ປີກໄກ່ປີ້ງ', en: 'Grilled wings', th: 'ปีกไก่ย่าง'),
    45000,
    MenuGroup.food,
  ),
  MenuSample(
    'CF01',
    (lo: 'ກາເຟລາວເຢັນ', en: 'Iced Lao coffee', th: 'กาแฟลาวเย็น'),
    25000,
    MenuGroup.drinks,
    modifiers: true,
  ),
  MenuSample(
    'BR01',
    (lo: 'ໂຊດາໝາກນາວ', en: 'Lime mint soda', th: 'โซดามะนาวมิ้นต์'),
    28000,
    MenuGroup.drinks,
  ),
  MenuSample(
    'FD02',
    (lo: 'ປາປີ້ງສະໝຸນໄພ', en: 'Herb-grilled fish', th: 'ปลาย่างสมุนไพร'),
    85000,
    MenuGroup.food,
    soldOut: true,
  ),
  MenuSample(
    'FD03',
    (lo: 'ຕຳໝາກຫຸ່ງ', en: 'Papaya salad', th: 'ส้มตำ'),
    35000,
    MenuGroup.food,
    modifiers: true,
  ),
  MenuSample(
    'BR02',
    (lo: 'ນ້ຳໝາກກ້ຽງ', en: 'Orange juice', th: 'น้ำส้ม'),
    20000,
    MenuGroup.drinks,
  ),
];

class PosProductCard extends StatelessWidget {
  const PosProductCard(
    this.item, {
    super.key,
    required this.onAdd,
    this.compact = false,
  });
  final MenuSample item;
  final VoidCallback onAdd;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final name = context.label(item.name);
    final photo = Image.asset(
      'assets/menu/${item.id}.jpg',
      package: 'pos_design_system',
      fit: BoxFit.cover,
      alignment: item.id == 'FD02' ? Alignment.bottomCenter : Alignment.center,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => ColoredBox(
        color: Theme.of(context).colorScheme.primaryContainer,
        child: Center(
          child: Icon(
            item.group == MenuGroup.food
                ? LucideIcons.utensils
                : LucideIcons.coffee,
          ),
        ),
      ),
    );
    final details = Padding(
      padding: const EdgeInsets.all(PosSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name, style: Theme.of(context).textTheme.titleMedium),
          Text(
            context.lak(item.price),
            style: Theme.of(context).textTheme.labelLarge,
          ),
          if (item.soldOut)
            PosStatusChip(context.tr('ໝົດ', 'Sold out', 'หมด'), PosTone.warning)
          else if (item.modifiers)
            Text(
              context.tr('ມີຕົວເລືອກ', 'Options available', 'มีตัวเลือก'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
    return PosPanel(
      padding: EdgeInsets.zero,
      child: Semantics(
        button: true,
        enabled: !item.soldOut,
        child: InkWell(
          onTap: item.soldOut ? null : onAdd,
          borderRadius: const BorderRadius.all(PosLayout.r12),
          child: compact
              ? Row(
                  children: [
                    ClipRRect(
                      borderRadius: const BorderRadius.horizontal(
                        left: PosLayout.r12,
                      ),
                      child: SizedBox(width: 86, height: 86, child: photo),
                    ),
                    Expanded(child: details),
                    if (!item.soldOut)
                      const Padding(
                        padding: EdgeInsets.only(right: PosSpace.md),
                        child: Icon(LucideIcons.plus, size: 18),
                      ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                        top: PosLayout.r12,
                      ),
                      child: AspectRatio(
                        aspectRatio: 1.65,
                        child: Opacity(
                          opacity: item.soldOut ? .55 : 1,
                          child: photo,
                        ),
                      ),
                    ),
                    details,
                  ],
                ),
        ),
      ),
    );
  }
}

typedef DraftKey = ({MenuSample item, int option, String note});

class SellExample extends StatefulWidget {
  const SellExample({super.key});

  @override
  State<SellExample> createState() => _SellExampleState();
}

class _SellExampleState extends State<SellExample> {
  final _search = TextEditingController();
  final _draft = <DraftKey, int>{};
  bool _list = false;
  MenuGroup? _group;
  String? _ticket;

  int _price(DraftKey key) => key.item.price + (key.option == 1 ? 5000 : 0);
  int get _count => _draft.values.fold(0, (sum, value) => sum + value);
  int get _total => _draft.entries.fold(
    0,
    (sum, line) => sum + _price(line.key) * line.value,
  );

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _add(MenuSample item) async {
    final selection = item.modifiers
        ? await posBottomSheet<({int option, int quantity, String note})>(
            context,
            context.label(item.name),
            (_) => ModifierExample(item),
          )
        : (option: 0, quantity: 1, note: '');
    if (selection == null || !mounted) return;
    final key = (item: item, option: selection.option, note: selection.note);
    setState(
      () =>
          _draft[key] = ((_draft[key] ?? 0) + selection.quantity).clamp(1, 99),
    );
  }

  void _quantity(DraftKey key, int quantity) {
    setState(() {
      if (quantity == 0) {
        _draft.remove(key);
      } else {
        _draft[key] = quantity;
      }
    });
  }

  Future<void> _chooseTicket(BuildContext cartContext) async {
    Navigator.pop(cartContext);
    final ticket = await posBottomSheet<String>(
      context,
      context.tr('ເລືອກບິນອໍເດີ', 'Choose a ticket', 'เลือกบิลออเดอร์'),
      (_) => const PosTicketPicker(),
    );
    if (!mounted || ticket == null) return;
    setState(() => _ticket = ticket);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(milliseconds: 2500),
        content: Text(
          context.tr(
            'ຮ່າງສຳລັບ $ticket · ລໍຖ້າສົ່ງ',
            'Draft for $ticket · Pending',
            'ฉบับร่างสำหรับ $ticket · รอส่ง',
          ),
        ),
      ),
    );
  }

  Widget _cart(
    BuildContext context, {
    required VoidCallback refresh,
    required VoidCallback choose,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_ticket case final ticket?) ...[
          Text(ticket, style: Theme.of(context).textTheme.titleMedium),
          const PosSyncIndicator(PosSync.pending),
          const SizedBox(height: PosSpace.md),
        ],
        if (_draft.isEmpty)
          PosEmptyState(
            context.tr('ກະຕ່າຫວ່າງ', 'Cart is empty', 'ตะกร้าว่าง'),
            context.tr(
              'ເລືອກລາຍການຈາກເມນູ',
              'Choose an item from the menu',
              'เลือกรายการจากเมนู',
            ),
          ),
        for (final line in _draft.entries) ...[
          Text(
            context.label(line.key.item.name),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (line.key.option == 1)
            Text(context.tr('ເພີ່ມພິເສດ', 'Extra', 'เพิ่มพิเศษ')),
          if (line.key.note.isNotEmpty) Text(line.key.note),
          Text(context.lak(_price(line.key) * line.value)),
          PosQuantityStepper(
            value: line.value,
            min: 0,
            onChanged: (quantity) {
              _quantity(line.key, quantity);
              refresh();
            },
          ),
          const Divider(),
        ],
        const SizedBox(height: PosSpace.md),
        Text(
          context.lak(_total),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: PosSpace.md),
        PosButton(
          context.tr(
            'ເລືອກບິນສຳລັບຮ່າງ',
            'Choose ticket for draft',
            'เลือกบิลสำหรับฉบับร่าง',
          ),
          height: PosLayout.send,
          icon: LucideIcons.ticket,
          onPressed: _draft.isEmpty ? null : choose,
        ),
      ],
    );
  }

  Future<void> _openCart() => posBottomSheet<void>(
    context,
    context.tr('ກະຕ່າ', 'Cart', 'ตะกร้า'),
    (_) => StatefulBuilder(
      builder: (context, setCartState) => _cart(
        context,
        refresh: () => setCartState(() {}),
        choose: () => _chooseTicket(context),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final query = _search.text.trim().toLowerCase();
      final visible = menu
          .where(
            (item) =>
                (_group == null || item.group == _group) &&
                [
                  item.id,
                  item.name.lo,
                  item.name.en,
                  item.name.th,
                ].any((s) => s.toLowerCase().contains(query)),
          )
          .toList();
      final split = constraints.maxWidth >= 680;
      final catalog = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: PosSearchBar(
                  controller: _search,
                  label: context.tr('ຄົ້ນຫາເມນູ', 'Search menu', 'ค้นหาเมนู'),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: PosSpace.sm),
              PosIconButton(
                _list ? LucideIcons.layoutGrid : LucideIcons.list,
                _list
                    ? context.tr('ມຸມມອງຕາຕະລາງ', 'Grid view', 'มุมมองตาราง')
                    : context.tr('ມຸມມອງລາຍການ', 'List view', 'มุมมองรายการ'),
                onPressed: () => setState(() => _list = !_list),
              ),
            ],
          ),
          const SizedBox(height: PosSpace.md),
          Wrap(
            spacing: PosSpace.sm,
            runSpacing: PosSpace.sm,
            children: [
              for (final group in [null, ...MenuGroup.values])
                ChoiceChip(
                  label: Text(
                    group == null
                        ? context.tr('ທັງໝົດ', 'All', 'ทั้งหมด')
                        : context.label(group.label),
                  ),
                  selected: _group == group,
                  onSelected: (_) => setState(() => _group = group),
                ),
            ],
          ),
          const SizedBox(height: PosSpace.md),
          if (visible.isEmpty)
            PosEmptyState(
              context.tr('ບໍ່ພົບເມນູ', 'No products found', 'ไม่พบสินค้า'),
              context.tr(
                'ລອງຄຳຄົ້ນອື່ນ',
                'Try a different search',
                'ลองคำค้นอื่น',
              ),
            )
          else
            LayoutBuilder(
              builder: (context, inner) {
                final columns = _list
                    ? 1
                    : inner.maxWidth >= 650
                    ? 3
                    : 2;
                final width =
                    (inner.maxWidth - (columns - 1) * PosSpace.md) / columns;
                return Wrap(
                  spacing: PosSpace.md,
                  runSpacing: PosSpace.md,
                  children: [
                    for (final item in visible)
                      SizedBox(
                        width: width,
                        child: PosProductCard(
                          item,
                          key: ValueKey(item.id),
                          onAdd: () => _add(item),
                          compact: _list,
                        ),
                      ),
                  ],
                );
              },
            ),
        ],
      );
      if (split) {
        return SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: PosSpace.xl),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: catalog),
              const SizedBox(width: PosSpace.xl),
              SizedBox(
                width: 270,
                child: PosPanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        context.tr('ກະຕ່າ', 'Cart', 'ตะกร้า'),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: PosSpace.md),
                      _cart(context, refresh: () {}, choose: _openCart),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      }
      final cartBar = SizedBox(
        width: double.infinity,
        child: PosCartBar(
          count: _count,
          total: _total,
          onPressed: _draft.isEmpty ? null : _openCart,
        ),
      );
      if (constraints.maxHeight < 400 ||
          MediaQuery.textScalerOf(context).scale(16) > 24) {
        return ListView(
          children: [
            cartBar,
            const SizedBox(height: PosSpace.lg),
            catalog,
          ],
        );
      }
      return Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: PosSpace.lg),
              child: catalog,
            ),
          ),
          cartBar,
        ],
      );
    },
  );
}

class ModifierExample extends StatefulWidget {
  const ModifierExample(this.item, {super.key});
  final MenuSample item;
  @override
  State<ModifierExample> createState() => _ModifierExampleState();
}

class _ModifierExampleState extends State<ModifierExample> {
  int? _option;
  int _quantity = 1;
  String _note = '';

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(context.tr('ເລືອກ 1 ຢ່າງ', 'Choose 1 option', 'เลือก 1 ตัวเลือก')),
      Wrap(
        spacing: PosSpace.sm,
        children: [
          for (var option = 0; option <= 1; option++)
            ChoiceChip(
              label: Text(
                option == 0
                    ? context.tr('ປົກກະຕິ', 'Standard', 'ปกติ')
                    : context.tr(
                        'ເພີ່ມພິເສດ +${context.lak(5000)}',
                        'Extra +${context.lak(5000)}',
                        'เพิ่มพิเศษ +${context.lak(5000)}',
                      ),
              ),
              selected: _option == option,
              onSelected: (_) => setState(() => _option = option),
            ),
        ],
      ),
      PosQuantityStepper(
        value: _quantity,
        onChanged: (value) => setState(() => _quantity = value),
      ),
      PosTextField(
        label: context.tr('ໝາຍເຫດ', 'Note', 'หมายเหตุ'),
        onChanged: (value) => _note = value,
      ),
      const SizedBox(height: PosSpace.lg),
      PosButton(
        context.tr(
          'ເພີ່ມ · ${context.lak((widget.item.price + (_option == 1 ? 5000 : 0)) * _quantity)}',
          'Add · ${context.lak((widget.item.price + (_option == 1 ? 5000 : 0)) * _quantity)}',
          'เพิ่ม · ${context.lak((widget.item.price + (_option == 1 ? 5000 : 0)) * _quantity)}',
        ),
        onPressed: _option == null
            ? null
            : () => Navigator.pop(context, (
                option: _option!,
                quantity: _quantity,
                note: _note,
              )),
      ),
    ],
  );
}

class PosTicketPicker extends StatefulWidget {
  const PosTicketPicker({super.key});
  @override
  State<PosTicketPicker> createState() => _PosTicketPickerState();
}

class _PosTicketPickerState extends State<PosTicketPicker> {
  final _search = TextEditingController();
  static const _names = [
    (lo: 'ສາລາ 05', en: 'Sala 05', th: 'ศาลา 05'),
    (lo: 'VIP', en: 'VIP', th: 'VIP'),
  ];

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final name = _search.text.trim();
    final duplicate = _names.any(
      (entry) => context.label(entry).toLowerCase() == name.toLowerCase(),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PosSearchBar(
          controller: _search,
          label: context.tr(
            'ຄົ້ນຫາ ຫຼື ຕັ້ງຊື່ບິນ',
            'Search or name a ticket',
            'ค้นหาหรือตั้งชื่อบิล',
          ),
          onChanged: (_) => setState(() {}),
        ),
        Wrap(
          spacing: PosSpace.sm,
          children: [
            for (final preset in [
              context.tr('ກັບບ້ານ', 'Takeaway', 'กลับบ้าน'),
              context.label(_names.first),
            ])
              ActionChip(
                label: Text(preset),
                onPressed: () => setState(() => _search.text = preset),
              ),
          ],
        ),
        for (final (index, entry) in _names.indexed)
          if (context.label(entry).toLowerCase().contains(name.toLowerCase()))
            PosButton(
              '${context.label(entry)} · #012${index + 5}',
              kind: PosButtonKind.secondary,
              onPressed: () => Navigator.pop(
                context,
                '${context.label(entry)} #012${index + 5}',
              ),
            ),
        if (duplicate)
          PosStatusChip(
            context.tr(
              'ມີບິນຊື່ນີ້ແລ້ວ',
              'A ticket already has this name',
              'มีบิลชื่อนี้แล้ว',
            ),
            PosTone.warning,
          ),
        const SizedBox(height: PosSpace.md),
        PosButton(
          context.tr('ບິນໃໝ່', 'New ticket', 'บิลใหม่'),
          onPressed: name.isEmpty
              ? null
              : () async {
                  if (duplicate &&
                      await posConfirmDialog(
                            context,
                            context.tr(
                              'ສ້າງບິນຊື່ຊ້ຳ?',
                              'Create a ticket with the same name?',
                              'สร้างบิลชื่อซ้ำหรือไม่',
                            ),
                          ) ==
                          null) {
                    return;
                  }
                  if (context.mounted) Navigator.pop(context, name);
                },
        ),
      ],
    );
  }
}

enum PosTender { cash, transfer, mixed }

class PosPaymentSelector extends StatefulWidget {
  const PosPaymentSelector({super.key, required this.total});
  final int total;
  @override
  State<PosPaymentSelector> createState() => _PosPaymentSelectorState();
}

class _PosPaymentSelectorState extends State<PosPaymentSelector> {
  PosTender _method = PosTender.cash;
  final _cash = TextEditingController();
  final _transfer = TextEditingController();
  bool _checked = false;

  @override
  void dispose() {
    _cash.dispose();
    _transfer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cash = _method == PosTender.transfer
        ? 0
        : int.tryParse(_cash.text) ?? 0;
    final transfer = switch (_method) {
      PosTender.cash => 0,
      PosTender.transfer => widget.total,
      PosTender.mixed => int.tryParse(_transfer.text) ?? 0,
    };
    final invalidMix =
        _method == PosTender.mixed &&
        (transfer == 0 || transfer >= widget.total);
    final difference = cash + transfer - widget.total;
    final valid =
        !invalidMix &&
        difference >= 0 &&
        (_method == PosTender.cash || _checked);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.lak(widget.total),
          style: Theme.of(context).textTheme.headlineLarge,
        ),
        Wrap(
          spacing: PosSpace.sm,
          children: [
            for (final (method, label) in [
              (PosTender.cash, context.tr('ເງິນສົດ', 'Cash', 'เงินสด')),
              (
                PosTender.transfer,
                context.tr('ເງິນໂອນ', 'Transfer', 'เงินโอน'),
              ),
              (PosTender.mixed, context.tr('ປະສົມ', 'Mixed', 'ผสม')),
            ])
              ChoiceChip(
                label: Text(label),
                selected: _method == method,
                onSelected: (_) => setState(() {
                  _method = method;
                  _checked = false;
                }),
              ),
          ],
        ),
        const SizedBox(height: PosSpace.md),
        if (_method == PosTender.mixed)
          PosTextField(
            label: context.tr('ຈຳນວນເງິນໂອນ', 'Transfer amount', 'ยอดโอน'),
            controller: _transfer,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(9),
            ],
            onChanged: (_) => setState(() => _checked = false),
          ),
        if (_method != PosTender.cash)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _checked,
            title: Text(
              context.tr(
                'ຕົວຢ່າງ: ກວດຍອດໂອນແລ້ວ',
                'Example: transfer checked',
                'ตัวอย่าง: ตรวจสอบยอดโอนแล้ว',
              ),
            ),
            onChanged: (value) => setState(() => _checked = value ?? false),
          ),
        if (_method != PosTender.transfer) ...[
          PosTextField(
            label: context.tr('ຮັບເງິນສົດ', 'Cash received', 'รับเงินสด'),
            controller: _cash,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(9),
            ],
            onChanged: (_) => setState(() {}),
          ),
          PosButton(
            context.tr('ຈ່າຍພໍດີ', 'Exact cash', 'เงินสดพอดี'),
            kind: PosButtonKind.tertiary,
            onPressed: invalidMix
                ? null
                : () =>
                      setState(() => _cash.text = '${widget.total - transfer}'),
          ),
        ],
        if (invalidMix)
          PosStatusChip(
            context.tr(
              'ກວດຈຳນວນເງິນໂອນ',
              'Check transfer amount',
              'ตรวจสอบยอดโอน',
            ),
            PosTone.warning,
          )
        else if (difference < 0)
          PosStatusChip(
            context.tr('ເງິນບໍ່ພໍ', 'Insufficient funds', 'ยอดเงินไม่พอ'),
            PosTone.warning,
          )
        else
          Text(
            context.tr(
              'ເງິນທອນ ${context.lak(difference)}',
              'Change ${context.lak(difference)}',
              'เงินทอน ${context.lak(difference)}',
            ),
          ),
        const SizedBox(height: PosSpace.md),
        PosButton(
          context.tr(
            'ເບິ່ງຕົວຢ່າງຊຳລະ',
            'Preview payment',
            'ดูตัวอย่างการชำระ',
          ),
          height: PosLayout.pay,
          onPressed: valid
              ? () => posConfirmDialog(
                  context,
                  context.tr('ກວດການຊຳລະ', 'Review payment', 'ตรวจสอบการชำระ'),
                )
              : null,
        ),
      ],
    );
  }
}
