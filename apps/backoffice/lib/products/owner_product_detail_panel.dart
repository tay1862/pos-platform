import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import '../catalog/owner_catalog_configuration.dart';
import 'owner_product_detail.dart';
import 'owner_product_modifier_panel.dart';
import 'owner_product_route.dart';
import 'owner_product_route_panel.dart';

class OwnerProductDetailPanel extends StatefulWidget {
  const OwnerProductDetailPanel({
    super.key,
    required this.id,
    required this.reader,
    required this.close,
    this.openDraft,
  });

  final String id;
  final OwnerProductDetailReader reader;
  final VoidCallback close;
  final ValueChanged<ProductSettings>? openDraft;

  @override
  State<OwnerProductDetailPanel> createState() =>
      _OwnerProductDetailPanelState();
}

class _OwnerProductDetailPanelState extends State<OwnerProductDetailPanel> {
  static const _modifierPageSize = 6;
  int _modifierLimit = _modifierPageSize;
  late Future<ProductSettings?> _request = _read();

  Future<ProductSettings?> _read() async {
    // Observe a fast failure before the rebuilt FutureBuilder subscribes.
    try {
      return await widget.reader.readProductDetail(widget.id);
    } catch (_) {
      return null;
    }
  }

  void _retry() {
    final request = _read();
    setState(() {
      _request = request;
    });
  }

  @override
  Widget build(BuildContext context) {
    final title = context.tr(
      'ລາຍລະອຽດສິນຄ້າ',
      'Product details',
      'รายละเอียดสินค้า',
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.close,
      },
      child: PosPanel(
        padding: const EdgeInsets.all(PosCompact.panel),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: PosSpace.sm,
              runSpacing: PosCompact.gap,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
                TextButton(
                  autofocus: true,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(PosLayout.target, PosLayout.target),
                  ),
                  onPressed: widget.close,
                  child: Text(
                    context.tr(
                      'ກັບຫາລາຍການ',
                      'Back to products',
                      'กลับไปยังสินค้า',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: PosCompact.gap),
            FutureBuilder<ProductSettings?>(
              future: _request,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return Semantics(
                    liveRegion: true,
                    label: context.tr(
                      'ກຳລັງໂຫຼດສິນຄ້າ',
                      'Loading product',
                      'กำลังโหลดสินค้า',
                    ),
                    child: const LinearProgressIndicator(),
                  );
                }
                return switch (snapshot.data) {
                  final product? => _settings(context, product),
                  _ => PosErrorState(reference: title, retry: _retry),
                };
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _settings(BuildContext context, ProductSettings product) {
    final unavailable = context.tr('ບໍ່ລະບຸ', 'None', 'ไม่มี');
    final groupIds = product.modifierGroupIds;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(product.name, style: Theme.of(context).textTheme.titleLarge),
        if (widget.openDraft case final open?)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: PosButton(
              context.tr('ຮ່າງແກ້ໄຂ', 'Open edit draft', 'เปิดฉบับร่างแก้ไข'),
              kind: PosButtonKind.secondary,
              onPressed: () => open(product),
            ),
          ),
        const SizedBox(height: PosSpace.sm),
        Wrap(
          spacing: PosSpace.lg,
          runSpacing: PosSpace.sm,
          children: [
            _textField(context, 'SKU', product.sku),
            _textField(
              context,
              context.tr('ບາໂຄດ', 'Barcode', 'บาร์โค้ด'),
              product.barcode ?? unavailable,
            ),
            _field(
              context,
              context.tr('ໝວດໝູ່', 'Category', 'หมวดหมู่'),
              _ProductReferenceName(
                key: ValueKey(('category', product.categoryId)),
                id: product.categoryId,
                read: widget.reader.readProductCategoryName,
              ),
            ),
            _textField(
              context,
              context.tr('ລາຄາພື້ນຖານ', 'Shared base price', 'ราคาพื้นฐาน'),
              context.lak(product.basePriceLak),
            ),
            _textField(
              context,
              context.tr(
                'ລາຄາທີ່ໃຊ້ໃນສາຂາ',
                'Effective branch price',
                'ราคาที่ใช้ในสาขา',
              ),
              context.lak(product.effectivePriceLak),
            ),
            _textField(
              context,
              context.tr('ທີ່ມາຂອງລາຄາ', 'Price source', 'ที่มาของราคา'),
              product.branch.priceOverrideLak == null
                  ? context.tr(
                      'ໃຊ້ລາຄາພື້ນຖານ',
                      'Uses shared base price',
                      'ใช้ราคาพื้นฐาน',
                    )
                  : context.tr(
                      'ໃຊ້ລາຄາສະເພາະສາຂາ',
                      'Uses branch override',
                      'ใช้ราคาเฉพาะสาขา',
                    ),
            ),
            _textField(
              context,
              context.tr('ຮູບສິນຄ້າ', 'Product image', 'รูปสินค้า'),
              product.hasImage
                  ? context.tr('ມີຮູບແນບ', 'Image attached', 'แนบรูปแล้ว')
                  : context.tr('ບໍ່ມີຮູບ', 'No image', 'ไม่มีรูป'),
            ),
            _field(
              context,
              context.tr('ສະຖານະລາຍການ', 'Archive status', 'สถานะการเก็บถาวร'),
              PosStatusChip(
                product.archived
                    ? context.tr('ເກັບໄວ້', 'Archived', 'เก็บถาวร')
                    : context.tr('ໃຊ້ງານ', 'Active', 'ใช้งาน'),
                product.archived ? PosTone.warning : PosTone.info,
              ),
            ),
            _field(
              context,
              context.tr('ສະຖານະສາຂາ', 'Branch availability', 'สถานะสาขา'),
              PosStatusChip(
                product.branch.available
                    ? context.tr('ພ້ອມຂາຍ', 'Available', 'พร้อมขาย')
                    : context.tr('ໝົດ', 'Sold out', 'หมด'),
                product.branch.available ? PosTone.success : PosTone.warning,
              ),
            ),
            _textField(
              context,
              context.tr('ລຸ້ນສິນຄ້າ', 'Product version', 'รุ่นสินค้า'),
              '${product.version}',
            ),
            _textField(
              context,
              context.tr(
                'ລຸ້ນການຕັ້ງຄ່າສາຂາ',
                'Branch settings version',
                'รุ่นการตั้งค่าสาขา',
              ),
              '${product.branch.version}',
            ),
          ],
        ),
        if (widget.reader case final OwnerProductRouteReader reader) ...[
          const SizedBox(height: PosSpace.lg),
          OwnerProductRoutePanel(
            key: ValueKey((product.id, product.categoryId)),
            reader: reader,
            productId: product.id,
            categoryId: product.categoryId,
          ),
        ],
        const SizedBox(height: PosSpace.lg),
        Text(
          context.tr('ກຸ່ມຕົວເລືອກ', 'Modifier groups', 'กลุ่มตัวเลือก'),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: PosCompact.gap),
        if (groupIds.isEmpty)
          Text(unavailable)
        else
          Wrap(
            spacing: PosSpace.md,
            runSpacing: PosCompact.gap,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final id in groupIds.take(_modifierLimit))
                if (widget.reader
                    case final OwnerModifierGroupDetailReader reader)
                  OwnerProductModifierPanel(
                    key: ValueKey((product.id, 'modifier-detail', id)),
                    id: id,
                    reader: reader,
                    name: _ProductReferenceName(
                      key: ValueKey(('modifier', id)),
                      id: id,
                      read: widget.reader.readModifierGroupName,
                    ),
                  )
                else
                  _ProductReferenceName(
                    key: ValueKey(('modifier', id)),
                    id: id,
                    read: widget.reader.readModifierGroupName,
                  ),
              if (groupIds.length > _modifierLimit)
                PosButton(
                  context.tr('ເບິ່ງເພີ່ມ', 'Show more', 'ดูเพิ่มเติม'),
                  kind: PosButtonKind.secondary,
                  onPressed: () =>
                      setState(() => _modifierLimit += _modifierPageSize),
                ),
            ],
          ),
      ],
    );
  }

  Widget _textField(BuildContext context, String label, String value) =>
      _field(context, label, Text(value));

  Widget _field(BuildContext context, String label, Widget value) =>
      ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 144, maxWidth: 280),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: PosCompact.gap),
            value,
          ],
        ),
      );
}

class _ProductReferenceName extends StatefulWidget {
  const _ProductReferenceName({
    super.key,
    required this.id,
    required this.read,
  });

  final String id;
  final Future<String> Function(String id) read;

  @override
  State<_ProductReferenceName> createState() => _ProductReferenceNameState();
}

class _ProductReferenceNameState extends State<_ProductReferenceName> {
  late Future<String?> _name = _read();

  Future<String?> _read() async {
    try {
      return await widget.read(widget.id);
    } catch (_) {
      return null;
    }
  }

  void _retry() {
    final request = _read();
    setState(() {
      _name = request;
    });
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    future: _name,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return Text(
          context.tr('ກຳລັງໂຫຼດຊື່', 'Loading name', 'กำลังโหลดชื่อ'),
        );
      }
      if (snapshot.data case final name?) return Text(name);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.tr(
              'ລະຫັດ · ${widget.id}',
              'ID · ${widget.id}',
              'รหัส · ${widget.id}',
            ),
          ),
          TextButton(
            key: ValueKey(('retry-reference', widget.id)),
            style: TextButton.styleFrom(
              minimumSize: const Size(PosLayout.target, PosLayout.target),
            ),
            onPressed: _retry,
            child: Text(
              context.tr('ໂຫຼດຊື່ຄືນ', 'Retry name', 'โหลดชื่ออีกครั้ง'),
            ),
          ),
        ],
      );
    },
  );
}
