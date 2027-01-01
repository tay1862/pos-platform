import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import '../auth/owner_gateway.dart';
import 'owner_station_inventory.dart';

class OwnerStationInventoryPanel extends StatefulWidget {
  const OwnerStationInventoryPanel({
    super.key,
    required this.scope,
    required this.reader,
  });

  final StoreRef scope;
  final OwnerStationInventoryReader reader;

  @override
  State<OwnerStationInventoryPanel> createState() =>
      _OwnerStationInventoryPanelState();
}

class _OwnerStationInventoryPanelState
    extends State<OwnerStationInventoryPanel> {
  bool _open = false;

  @override
  void didUpdateWidget(OwnerStationInventoryPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope ||
        !identical(oldWidget.reader, widget.reader)) {
      _open = false;
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      OutlinedButton.icon(
        icon: Icon(_open ? Icons.expand_less : Icons.inventory_2_outlined),
        onPressed: () => setState(() => _open = !_open),
        label: Text(
          _open
              ? context.tr(
                  'ປິດລາຍການສະຖານີ',
                  'Close stations',
                  'ปิดรายการสถานี',
                )
              : context.tr(
                  'ລາຍການສະຖານີ',
                  'Production stations',
                  'รายการสถานีผลิต',
                ),
        ),
      ),
      if (_open) ...[
        const SizedBox(height: PosSpace.sm),
        _StationInventory(reader: widget.reader),
      ],
    ],
  );
}

class _StationInventory extends StatefulWidget {
  const _StationInventory({required this.reader});

  final OwnerStationInventoryReader reader;

  @override
  State<_StationInventory> createState() => _StationInventoryState();
}

class _StationInventoryState extends State<_StationInventory> {
  late Future<List<StationInventoryRow>?> _request = _read();

  Future<List<StationInventoryRow>?> _read() async {
    try {
      return await widget.reader.readStations();
    } catch (_) {
      return null;
    }
  }

  void _reload() {
    final request = _read();
    setState(() {
      _request = request;
    });
  }

  @override
  Widget build(BuildContext context) {
    final title = context.tr(
      'ການຕັ້ງຄ່າສະຖານີຂອງສາຂາ · ອ່ານຢ່າງດຽວ',
      'Selected branch station configuration · Read only',
      'การตั้งค่าสถานีของสาขา · อ่านอย่างเดียว',
    );
    return PosPanel(
      padding: const EdgeInsets.all(PosCompact.panel),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: PosSpace.sm,
        children: [
          Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
          FutureBuilder<List<StationInventoryRow>?>(
            future: _request,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return Semantics(
                  liveRegion: true,
                  label: context.tr(
                    'ກຳລັງໂຫຼດສະຖານີ',
                    'Loading stations',
                    'กำลังโหลดสถานี',
                  ),
                  child: const LinearProgressIndicator(),
                );
              }
              final stations = snapshot.data;
              if (stations == null) {
                return PosErrorState(reference: title, retry: _reload);
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: PosCompact.gap,
                children: [
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: PosButton(
                      context.tr(
                        'ໂຫຼດສະຖານີຄືນ',
                        'Refresh stations',
                        'โหลดสถานีใหม่',
                      ),
                      kind: PosButtonKind.secondary,
                      onPressed: _reload,
                    ),
                  ),
                  if (stations.isEmpty)
                    Text(
                      context.tr(
                        'ສາຂານີ້ຍັງບໍ່ມີສະຖານີທີ່ຕັ້ງໄວ້',
                        'No stations configured for this branch',
                        'สาขานี้ยังไม่มีสถานีที่ตั้งค่าไว้',
                      ),
                    ),
                  for (final station in stations)
                    _StationConfiguration(
                      key: ValueKey(station.id),
                      station: station,
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _StationConfiguration extends StatelessWidget {
  const _StationConfiguration({super.key, required this.station});

  final StationInventoryRow station;

  IconData get _icon => switch (station.iconKey.toLowerCase()) {
    'kitchen' || 'grill' => Icons.restaurant,
    'bar' || 'drinks' => Icons.local_bar,
    'coffee' => Icons.coffee,
    'dessert' => Icons.icecream,
    _ => Icons.room_service_outlined,
  };

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: PosCompact.gap,
    children: [
      const Divider(),
      Row(
        children: [
          ExcludeSemantics(child: Icon(_icon, size: PosCompact.icon)),
          const SizedBox(width: PosSpace.sm),
          Expanded(
            child: Text(
              station.name,
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
        ],
      ),
      Wrap(
        spacing: PosSpace.md,
        runSpacing: PosCompact.gap,
        children: [
          PosStatusChip(
            station.active
                ? context.tr(
                    'ສະຖານະຕັ້ງຄ່າ · ເປີດໃຊ້',
                    'Configured status · Active',
                    'สถานะที่ตั้งไว้ · เปิดใช้งาน',
                  )
                : context.tr(
                    'ສະຖານະຕັ້ງຄ່າ · ປິດໃຊ້',
                    'Configured status · Inactive',
                    'สถานะที่ตั้งไว้ · ปิดใช้งาน',
                  ),
            station.active ? PosTone.success : PosTone.warning,
          ),
          PosStatusChip(
            station.kdsEnabled
                ? context.tr('ເປີດ KDS', 'KDS enabled', 'เปิดใช้ KDS')
                : context.tr('ປິດ KDS', 'KDS disabled', 'ปิดใช้ KDS'),
            station.kdsEnabled ? PosTone.info : PosTone.warning,
          ),
        ],
      ),
      Wrap(
        spacing: PosSpace.md,
        runSpacing: PosCompact.gap,
        children: [
          Text(
            context.tr(
              'ໄອຄອນ · ${station.iconKey}',
              'Icon · ${station.iconKey}',
              'ไอคอน · ${station.iconKey}',
            ),
          ),
          Text(
            context.tr(
              'ເວລາເປົ້າໝາຍ · ${station.targetSeconds} ວິນາທີ',
              'Target time · ${station.targetSeconds} s',
              'เวลาเป้าหมาย · ${station.targetSeconds} วินาที',
            ),
          ),
          Text(
            context.tr(
              'ເວີຊັນ · ${station.version}',
              'Version · ${station.version}',
              'เวอร์ชัน · ${station.version}',
            ),
          ),
        ],
      ),
    ],
  );
}
