import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import '../auth/owner_gateway.dart';
import 'owner_branch_settings.dart';

/// Closed by default. Removing the content cancels its interest in outstanding
/// futures, so a closed or replaced workspace cannot display an old response.
class OwnerBranchSettingsPanel extends StatefulWidget {
  const OwnerBranchSettingsPanel({
    super.key,
    required this.store,
    required this.reader,
  });

  final StoreRef store;
  final OwnerBranchSettingsReader reader;

  @override
  State<OwnerBranchSettingsPanel> createState() =>
      _OwnerBranchSettingsPanelState();
}

class _OwnerBranchSettingsPanelState extends State<OwnerBranchSettingsPanel> {
  bool _open = false;

  @override
  void didUpdateWidget(OwnerBranchSettingsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store ||
        !identical(oldWidget.reader, widget.reader)) {
      _open = false;
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      OutlinedButton.icon(
        icon: Icon(_open ? Icons.expand_less : Icons.settings_outlined),
        onPressed: () => setState(() => _open = !_open),
        label: Text(
          _open
              ? context.tr(
                  'ປິດການຕັ້ງຄ່າສາຂາ',
                  'Close branch settings',
                  'ปิดการตั้งค่าสาขา',
                )
              : context.tr(
                  'ການຕັ້ງຄ່າສາຂາ',
                  'Branch settings',
                  'การตั้งค่าสาขา',
                ),
        ),
      ),
      if (_open) ...[
        const SizedBox(height: PosSpace.sm),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(PosSpace.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  context.tr(
                    'ຄ່າປັດຈຸບັນ · ອ່ານຢ່າງດຽວ',
                    'Current configuration · Read only',
                    'ค่าปัจจุบัน · อ่านอย่างเดียว',
                  ),
                ),
                const SizedBox(height: PosSpace.md),
                _ReadSection<BranchProfile>(
                  title: context.tr(
                    'ຂໍ້ມູນສາຂາ',
                    'Branch profile',
                    'ข้อมูลสาขา',
                  ),
                  read: () => widget.reader.readBranchProfile(widget.store),
                  render: _profile,
                ),
                const Divider(),
                _ReadSection<BranchSettings>(
                  title: context.tr(
                    'ຄ່າເລີ່ມຕົ້ນຂອງຮ້ານ',
                    'Store defaults',
                    'ค่าเริ่มต้นของร้าน',
                  ),
                  read: () => widget.reader.readBranchSettings(widget.store),
                  render: _settings,
                ),
                const SizedBox(height: PosSpace.sm),
                Text(
                  context.tr(
                    'ຄ່າຂອງສາຂາເທົ່ານັ້ນ; ບໍ່ແກ້ໄຂໂທນແອັບ ຫຼື ວັນຂາຍ.',
                    'Branch configuration only; does not change app appearance or business days.',
                    'เฉพาะค่าของสาขา ไม่เปลี่ยนหน้าตาแอปหรือวันขาย',
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ],
  );

  Widget _profile(BuildContext context, BranchProfile value) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _field(context.tr('ຊື່ສາຂາ', 'Branch name', 'ชื่อสาขา'), value.name),
      _field(context.tr('ສະກຸນເງິນ', 'Currency', 'สกุลเงิน'), value.currency),
      _field(context.tr('ເຂດເວລາ', 'Timezone', 'เขตเวลา'), value.timezone),
      _field(
        context.tr(
          'ເວລາຕັດຮອບວັນຂາຍ',
          'Business day cutoff',
          'เวลาตัดรอบวันขาย',
        ),
        value.dayCutoff,
      ),
      _field(
        context.tr('ເວີຊັນຂໍ້ມູນສາຂາ', 'Profile version', 'เวอร์ชันข้อมูลสาขา'),
        '${value.version}',
      ),
      _field(
        context.tr(
          'ເວີຊັນເວລາທຸລະກິດ',
          'Business time version',
          'เวอร์ชันเวลาธุรกิจ',
        ),
        '${value.businessTimeVersion}',
      ),
    ],
  );

  Widget _settings(BuildContext context, BranchSettings value) {
    final theme = switch (value.theme) {
      StoreTheme.system => context.tr('ຕາມລະບົບ', 'System', 'ตามระบบ'),
      StoreTheme.light => context.tr('ສະຫວ່າງ', 'Light', 'สว่าง'),
      StoreTheme.dark => context.tr('ມືດ', 'Dark', 'มืด'),
    };
    final weekdays = [
      context.tr('ຈັນ', 'Mon', 'จันทร์'),
      context.tr('ອັງຄານ', 'Tue', 'อังคาร'),
      context.tr('ພຸດ', 'Wed', 'พุธ'),
      context.tr('ພະຫັດ', 'Thu', 'พฤหัสบดี'),
      context.tr('ສຸກ', 'Fri', 'ศุกร์'),
      context.tr('ເສົາ', 'Sat', 'เสาร์'),
      context.tr('ອາທິດ', 'Sun', 'อาทิตย์'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _field(
          context.tr(
            'ໂທນເລີ່ມຕົ້ນຮ້ານ',
            'Store default theme',
            'ธีมเริ่มต้นของร้าน',
          ),
          theme,
        ),
        _field(
          context.tr('ວັນເປີດຮ້ານ', 'Operating days', 'วันเปิดร้าน'),
          value.operatingDays.map((day) => weekdays[day - 1]).join(', '),
        ),
        _field(
          context.tr(
            'ເວີຊັນການຕັ້ງຄ່າ',
            'Settings version',
            'เวอร์ชันการตั้งค่า',
          ),
          '${value.version}',
        ),
        if (value.version == 0)
          Text(
            context.tr(
              'ຄ່າເລີ່ມຕົ້ນຍ້ອນຍັງບໍ່ມີການຕັ້ງຄ່າ',
              'Defaults because no settings row exists',
              'ค่าเริ่มต้นเนื่องจากยังไม่มีการตั้งค่า',
            ),
          ),
      ],
    );
  }

  Widget _field(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: PosSpace.xs),
    child: Text('$label: $value'),
  );
}

/// Each read has its own lifecycle. A failure in one never hides the other.
/// Catch even an immediate rejected future before FutureBuilder subscribes.
class _ReadSection<T extends Object> extends StatefulWidget {
  const _ReadSection({
    required this.title,
    required this.read,
    required this.render,
  });

  final String title;
  final Future<T> Function() read;
  final Widget Function(BuildContext, T) render;

  @override
  State<_ReadSection<T>> createState() => _ReadSectionState<T>();
}

class _ReadSectionState<T extends Object> extends State<_ReadSection<T>> {
  late Future<T?> _future = _read();

  Future<T?> _read() async {
    try {
      return await widget.read();
    } catch (_) {
      return null;
    }
  }

  void _reload(Future<T?> displayed) {
    if (!mounted || !identical(_future, displayed)) return;
    final next = _read();
    setState(() {
      _future = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    final displayed = _future;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.title, style: Theme.of(context).textTheme.titleMedium),
        FutureBuilder<T?>(
          future: displayed,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const LinearProgressIndicator();
            }
            final value = snapshot.data;
            if (value == null) {
              return PosErrorState(
                reference: widget.title,
                retry: () => _reload(displayed),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                widget.render(context, value),
                TextButton(
                  onPressed: () => _reload(displayed),
                  child: Text(
                    context.tr(
                      'ໂຫຼດຄືນ: ${widget.title}',
                      'Refresh: ${widget.title}',
                      'โหลดใหม่: ${widget.title}',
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
