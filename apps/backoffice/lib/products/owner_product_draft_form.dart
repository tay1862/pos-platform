import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import 'owner_product_basic_draft.dart';
import 'owner_product_catalog.dart';

class OwnerProductDraftForm extends StatefulWidget {
  const OwnerProductDraftForm({
    super.key,
    required this.initial,
    required this.currentVersion,
    required this.catalog,
    required this.onChanged,
    required this.close,
    this.discard,
  });

  final ProductBasicDraft initial;
  final int currentVersion;
  final OwnerProductReader catalog;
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
  late final _name = TextEditingController(text: widget.initial.name);
  late final _sku = TextEditingController(text: widget.initial.sku);
  late final _barcode = TextEditingController(text: widget.initial.barcode);
  late final _price = TextEditingController(text: widget.initial.price);
  late String _category = widget.initial.categoryId;
  String? _next;
  bool _loading = false, _failed = false, _review = false;
  bool _reviewFailed = false;

  ProductBasicDraft get _draft => ProductBasicDraft(
    version: widget.initial.version,
    name: _name.text,
    sku: _sku.text,
    barcode: _barcode.text,
    price: _price.text,
    categoryId: _category,
  );

  @override
  void initState() {
    super.initState();
    unawaited(_readCategories());
  }

  @override
  void dispose() {
    for (final controller in [_name, _sku, _barcode, _price]) {
      controller.dispose();
    }
    super.dispose();
  }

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
