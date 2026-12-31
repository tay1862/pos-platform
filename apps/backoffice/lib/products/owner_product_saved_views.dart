import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import 'owner_product_catalog.dart';

/// Immutable applied query, never a cursor or persistent account preference.
final class ProductSavedView {
  const ProductSavedView(this.name, this.query);

  final String name;
  final ProductQuery query;
  static const maximum = 10;

  static String nameKey(String name) => name.trim().toLowerCase();

  static bool validName(String name, Iterable<String> existing) {
    final trimmed = name.trim();
    return trimmed.isNotEmpty &&
        trimmed.runes.length <= 40 &&
        !name.runes.any(
          (rune) => rune < 0x20 || (rune >= 0x7f && rune <= 0x9f),
        ) &&
        !existing.contains(nameKey(trimmed));
  }
}

class ProductSavedViewNameDialog extends StatefulWidget {
  const ProductSavedViewNameDialog({super.key, required this.existing});
  final Set<String> existing;

  @override
  State<ProductSavedViewNameDialog> createState() =>
      _ProductSavedViewNameDialogState();
}

class _ProductSavedViewNameDialogState
    extends State<ProductSavedViewNameDialog> {
  String _name = '';

  @override
  Widget build(BuildContext context) {
    final valid = ProductSavedView.validName(_name, widget.existing);
    return AlertDialog(
      title: Text(
        context.tr(
          'ເກັບຕົວກອງປັດຈຸບັນ',
          'Save applied filters',
          'บันทึกตัวกรองที่ใช้',
        ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr(
              'ເກັບສະເພາະຄຳຄົ້ນທີ່ກົດຄົ້ນຫາແລ້ວ ແລະຕົວກອງທີ່ໃຊ້ຢູ່',
              'Saves the submitted search and applied filters only.',
              'บันทึกเฉพาะคำค้นที่ส่งแล้วและตัวกรองที่ใช้อยู่',
            ),
          ),
          const SizedBox(height: PosSpace.sm),
          TextField(
            autofocus: true,
            onChanged: (value) => setState(() => _name = value),
            decoration: InputDecoration(
              labelText: context.tr('ຊື່ຕົວກອງ', 'Filter name', 'ชื่อตัวกรอง'),
              helperText: context.tr(
                'ຊື່ບໍ່ຊ້ຳ · ບໍ່ເກີນ 40 ຕົວ',
                'Unique name · up to 40 characters',
                'ชื่อไม่ซ้ำ · ไม่เกิน 40 ตัวอักษร',
              ),
              errorText: _name.isNotEmpty && !valid
                  ? context.tr(
                      'ກວດຊື່ຕົວກອງ',
                      'Check the filter name',
                      'ตรวจสอบชื่อตัวกรอง',
                    )
                  : null,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('ຍົກເລີກ', 'Cancel', 'ยกเลิก')),
        ),
        PosButton(
          context.tr('ເກັບຕົວກອງ', 'Save filter', 'บันทึกตัวกรอง'),
          onPressed: valid
              ? () => Navigator.of(context).pop(_name.trim())
              : null,
        ),
      ],
    );
  }
}
