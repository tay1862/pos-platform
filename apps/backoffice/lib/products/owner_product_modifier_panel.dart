import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import '../catalog/owner_catalog_configuration.dart';

/// Current shared group configuration, not an order or historical snapshot.
class OwnerProductModifierPanel extends StatefulWidget {
  const OwnerProductModifierPanel({
    super.key,
    required this.id,
    required this.reader,
    required this.name,
  });

  final String id;
  final OwnerModifierGroupDetailReader reader;
  final Widget name;

  @override
  State<OwnerProductModifierPanel> createState() =>
      _OwnerProductModifierPanelState();
}

class _OwnerProductModifierPanelState extends State<OwnerProductModifierPanel> {
  Future<ModifierGroupSettings?>? _request;
  int _visible = 10;

  @override
  void didUpdateWidget(OwnerProductModifierPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id || oldWidget.reader != widget.reader) {
      _request = null;
      _visible = 10;
    }
  }

  Future<ModifierGroupSettings?> _read() async {
    final id = widget.id;
    try {
      final group = await widget.reader.readModifierGroupDetails(id);
      return group.id == id ? group : null;
    } catch (_) {
      return null;
    }
  }

  void _load() => setState(() {
    _visible = 10;
    _request = _read();
  });

  @override
  Widget build(BuildContext context) {
    final request = _request;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: PosPanel(
        padding: const EdgeInsets.all(PosCompact.panel),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            widget.name,
            const SizedBox(height: PosCompact.gap),
            if (request == null)
              PosButton(
                context.tr(
                  'ເບິ່ງລາຍລະອຽດຕົວເລືອກ',
                  'View modifier details',
                  'ดูรายละเอียดตัวเลือก',
                ),
                key: ValueKey(('view-product-modifier', widget.id)),
                kind: PosButtonKind.secondary,
                onPressed: _load,
              )
            else ...[
              PosButton(
                context.tr(
                  'ປິດລາຍລະອຽດຕົວເລືອກ',
                  'Close modifier details',
                  'ปิดรายละเอียดตัวเลือก',
                ),
                key: ValueKey(('close-product-modifier', widget.id)),
                kind: PosButtonKind.secondary,
                onPressed: () => setState(() => _request = null),
              ),
              const SizedBox(height: PosCompact.gap),
              FutureBuilder<ModifierGroupSettings?>(
                future: request,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const LinearProgressIndicator();
                  }
                  if (snapshot.data case final group?) {
                    return _settings(context, group);
                  }
                  return PosErrorState(
                    reference: context.tr(
                      'ກຸ່ມຕົວເລືອກ',
                      'Modifier group',
                      'กลุ่มตัวเลือก',
                    ),
                    retry: _load,
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _settings(BuildContext context, ModifierGroupSettings group) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        context.tr(
          'ການຕັ້ງຄ່າກຸ່ມປັດຈຸບັນ · ອ່ານຢ່າງດຽວ',
          'Current group configuration · read only',
          'การตั้งค่ากลุ่มปัจจุบัน · อ่านอย่างเดียว',
        ),
      ),
      Text(
        context.tr(
          'ຊື່ປັດຈຸບັນ: ${group.name}',
          'Current name: ${group.name}',
          'ชื่อปัจจุบัน: ${group.name}',
        ),
      ),
      Text(
        context.tr(
          'ເລືອກ ${group.minSelect}–${group.maxSelect}',
          'Select ${group.minSelect}–${group.maxSelect}',
          'เลือก ${group.minSelect}–${group.maxSelect}',
        ),
      ),
      Text(
        context.tr(
          'ສະບັບ: ${group.version}',
          'Version: ${group.version}',
          'รุ่น: ${group.version}',
        ),
      ),
      Text(
        context.tr(
          '${group.options.length} ຕົວເລືອກ',
          '${group.options.length} options',
          '${group.options.length} ตัวเลือก',
        ),
      ),
      for (final option in group.options.take(_visible))
        Padding(
          padding: const EdgeInsets.only(top: PosCompact.gap),
          child: Wrap(
            spacing: PosSpace.sm,
            runSpacing: PosCompact.gap,
            children: [
              Text(option.name),
              Text(context.lak(option.priceDeltaLak)),
              Text(
                option.active
                    ? context.tr('ໃຊ້ງານ', 'Active', 'ใช้งาน')
                    : context.tr('ບໍ່ໃຊ້ງານ', 'Inactive', 'ไม่ใช้งาน'),
              ),
            ],
          ),
        ),
      if (group.options.length > _visible)
        PosButton(
          context.tr(
            'ເບິ່ງຕົວເລືອກເພີ່ມ',
            'Show more options',
            'ดูตัวเลือกเพิ่ม',
          ),
          kind: PosButtonKind.secondary,
          onPressed: () => setState(() => _visible += 10),
        ),
    ],
  );
}
