import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import '../auth/owner_gateway.dart';
import 'owner_station_routes.dart';

class OwnerStationRoutesPanel extends StatefulWidget {
  const OwnerStationRoutesPanel({
    super.key,
    required this.scope,
    required this.reader,
  });
  final StoreRef scope;
  final OwnerStationRoutesReader reader;
  @override
  State<OwnerStationRoutesPanel> createState() =>
      _OwnerStationRoutesPanelState();
}

class _OwnerStationRoutesPanelState extends State<OwnerStationRoutesPanel> {
  bool _open = false;
  @override
  void didUpdateWidget(OwnerStationRoutesPanel oldWidget) {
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
        icon: Icon(_open ? Icons.expand_less : Icons.alt_route),
        onPressed: () => setState(() => _open = !_open),
        label: Text(
          _open
              ? context.tr(
                  'ປິດເສັ້ນທາງອໍເດີ',
                  'Close order routes',
                  'ปิดเส้นทางออเดอร์',
                )
              : context.tr('ເສັ້ນທາງອໍເດີ', 'Order routes', 'เส้นทางออเดอร์'),
        ),
      ),
      if (_open) ...[
        const SizedBox(height: PosSpace.sm),
        _RouteList(reader: widget.reader),
      ],
    ],
  );
}

class _RouteList extends StatefulWidget {
  const _RouteList({required this.reader});
  final OwnerStationRoutesReader reader;
  @override
  State<_RouteList> createState() => _RouteListState();
}

class _RouteListState extends State<_RouteList> {
  late Future<List<ConfiguredRoute>?> _request = _read();
  RouteTargetKind? _target;
  String _destination = '';
  int _page = 0;
  static const _size = 10;

  Future<List<ConfiguredRoute>?> _read() async {
    try {
      return await widget.reader.readStationRoutes();
    } catch (_) {
      return null;
    }
  }

  void _refresh() {
    final request = _read();
    setState(() {
      _request = request;
      _target = null;
      _destination = '';
      _page = 0;
    });
  }

  String _targetLabel(BuildContext context, RouteTargetKind? kind) =>
      switch (kind) {
        null => context.tr('ທຸກປະເພດ', 'All types', 'ทุกประเภท'),
        RouteTargetKind.category => context.tr(
          'ໝວດອາຫານ · ຄ່າເລີ່ມຕົ້ນ',
          'Category default',
          'ค่าเริ่มต้นหมวดหมู่',
        ),
        RouteTargetKind.product => context.tr(
          'ສິນຄ້າ · ກຳນົດສະເພາະ',
          'Product configuration',
          'การตั้งค่าสินค้า',
        ),
      };
  String _bucket(ConfiguredRoute route) => switch (route.kind) {
    ConfiguredRouteKind.station ||
    ConfiguredRouteKind.inactiveStation => route.stationId!,
    ConfiguredRouteKind.unresolvedStation => 'unresolved',
    ConfiguredRouteKind.noProduction => 'none',
    ConfiguredRouteKind.inheritCategory => 'inherit',
  };
  String _destinationLabel(BuildContext context, ConfiguredRoute row) =>
      switch (row.kind) {
        ConfiguredRouteKind.station ||
        ConfiguredRouteKind.inactiveStation => row.stationName!,
        ConfiguredRouteKind.unresolvedStation => context.tr(
          'ບໍ່ພົບຈຸດປຸງ',
          'Unresolved station',
          'ไม่พบสถานี',
        ),
        ConfiguredRouteKind.noProduction => context.tr(
          'ບໍ່ສົ່ງຜະລິດ',
          'No production',
          'ไม่ส่งผลิต',
        ),
        ConfiguredRouteKind.inheritCategory => context.tr(
          'ຕາມໝວດ',
          'Inherit category',
          'ตามหมวดหมู่',
        ),
      };

  Widget _filterLabel(String label, bool largeText) => largeText
      ? ConstrainedBox(
          constraints: const BoxConstraints(minHeight: PosLayout.target),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            heightFactor: 1,
            child: Text(label, softWrap: true),
          ),
        )
      : Text(label, overflow: TextOverflow.ellipsis);

  @override
  Widget build(BuildContext context) {
    final largeText = PosCompact.largeText(context);
    final title = context.tr(
      'ເສັ້ນທາງທີ່ກຳນົດ · ອ່ານຢ່າງດຽວ',
      'Configured routes · Read only',
      'เส้นทางที่ตั้งไว้ · อ่านอย่างเดียว',
    );
    return PosPanel(
      padding: const EdgeInsets.all(PosCompact.panel),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: PosSpace.sm,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          Text(
            context.tr(
              'ສະແດງສະເພາະລາຍການທີ່ກຳນົດໃນສາຂາ; ບໍ່ແມ່ນອໍເດີຈິງ',
              'Only saved branch route rows; not live orders or all products.',
              'แสดงเฉพาะเส้นทางที่บันทึกในสาขา ไม่ใช่ออเดอร์จริงหรือสินค้าทั้งหมด',
            ),
          ),
          FutureBuilder<List<ConfiguredRoute>?>(
            future: _request,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const LinearProgressIndicator();
              }
              final rows = snapshot.data;
              if (rows == null) {
                return PosErrorState(reference: title, retry: _refresh);
              }
              final destinations = <String, String>{
                '': context.tr('ທຸກປາຍທາງ', 'All destinations', 'ทุกปลายทาง'),
              };
              for (final row in rows) {
                destinations[_bucket(row)] = _destinationLabel(context, row);
              }
              final filtered = rows
                  .where(
                    (row) =>
                        (_target == null || row.target == _target) &&
                        (_destination.isEmpty || _destination == _bucket(row)),
                  )
                  .toList();
              final visible = filtered.skip(_page * _size).take(_size);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: PosCompact.gap,
                children: [
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: PosButton(
                      context.tr(
                        'ໂຫຼດເສັ້ນທາງຄືນ',
                        'Refresh routes',
                        'โหลดเส้นทางใหม่',
                      ),
                      kind: PosButtonKind.secondary,
                      onPressed: _refresh,
                    ),
                  ),
                  if (rows.isEmpty)
                    Text(
                      context.tr(
                        'ຍັງບໍ່ມີເສັ້ນທາງທີ່ກຳນົດ',
                        'No configured routes',
                        'ยังไม่มีเส้นทางที่ตั้งไว้',
                      ),
                    )
                  else ...[
                    DropdownButton<String>(
                      key: const ValueKey('route-target-filter'),
                      value: _target?.name ?? '',
                      isExpanded: true,
                      itemHeight: largeText ? null : PosLayout.target,
                      items: [
                        for (final value in [null, ...RouteTargetKind.values])
                          DropdownMenuItem(
                            value: value?.name ?? '',
                            child: _filterLabel(
                              _targetLabel(context, value),
                              largeText,
                            ),
                          ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() {
                            _target = value.isEmpty
                                ? null
                                : RouteTargetKind.values.byName(value);
                            _page = 0;
                          });
                        }
                      },
                    ),
                    DropdownButton<String>(
                      key: const ValueKey('route-destination-filter'),
                      value: _destination,
                      isExpanded: true,
                      itemHeight: largeText ? null : PosLayout.target,
                      items: [
                        for (final entry in destinations.entries)
                          DropdownMenuItem(
                            value: entry.key,
                            child: _filterLabel(entry.value, largeText),
                          ),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() {
                            _destination = value;
                            _page = 0;
                          });
                        }
                      },
                    ),
                    Text(
                      context.tr(
                        'ໜ້າ ${_page + 1} · ${filtered.length} ລາຍການ',
                        'Page ${_page + 1} · ${filtered.length} routes',
                        'หน้า ${_page + 1} · ${filtered.length} เส้นทาง',
                      ),
                    ),
                    Wrap(
                      spacing: PosSpace.sm,
                      children: [
                        TextButton(
                          onPressed: _page == 0
                              ? null
                              : () => setState(() => _page--),
                          child: Text(
                            context.tr(
                              'ກ່ອນໜ້າ',
                              'Previous routes',
                              'ก่อนหน้า',
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: (_page + 1) * _size >= filtered.length
                              ? null
                              : () => setState(() => _page++),
                          child: Text(
                            context.tr('ຕໍ່ໄປ', 'Next routes', 'ถัดไป'),
                          ),
                        ),
                      ],
                    ),
                    if (filtered.isEmpty)
                      Text(
                        context.tr(
                          'ບໍ່ມີຜົນຕາມຕົວກອງ',
                          'No matching routes',
                          'ไม่มีเส้นทางตรงตัวกรอง',
                        ),
                      ),
                    for (final row in visible)
                      _RouteRow(
                        key: ValueKey((
                          row.target,
                          row.id,
                          row.version,
                          _request,
                        )),
                        route: row,
                        reader: widget.reader,
                        target: _targetLabel(context, row.target),
                        destination: _destinationLabel(context, row),
                      ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _RouteRow extends StatefulWidget {
  const _RouteRow({
    super.key,
    required this.route,
    required this.reader,
    required this.target,
    required this.destination,
  });
  final ConfiguredRoute route;
  final OwnerStationRoutesReader reader;
  final String target, destination;
  @override
  State<_RouteRow> createState() => _RouteRowState();
}

class _RouteRowState extends State<_RouteRow> {
  Future<String?>? _name;
  Future<String?> _read() async {
    try {
      return await widget.reader.readRouteTargetName(widget.route);
    } catch (_) {
      return null;
    }
  }

  void _load() {
    final read = _read();
    setState(() {
      _name = read;
    });
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: PosCompact.gap,
    children: [
      const Divider(),
      Text(widget.target, style: Theme.of(context).textTheme.titleSmall),
      Text(widget.route.id),
      Text(widget.destination),
      if (widget.route.kind == ConfiguredRouteKind.inactiveStation)
        Text(context.tr('ຈຸດປຸງປິດໃຊ້', 'Station inactive', 'สถานีปิดใช้งาน')),
      if (widget.route.kind == ConfiguredRouteKind.unresolvedStation)
        Text(widget.route.stationId!),
      Text(
        context.tr(
          'ເວີຊັນ ${widget.route.version}',
          'Version ${widget.route.version}',
          'เวอร์ชัน ${widget.route.version}',
        ),
      ),
      if (_name == null)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            onPressed: _load,
            child: Text(
              context.tr('ເບິ່ງຊື່ລາຍການ', 'Show target name', 'ดูชื่อรายการ'),
            ),
          ),
        )
      else
        FutureBuilder<String?>(
          future: _name,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const LinearProgressIndicator();
            }
            if (snapshot.data case final name?) return Text(name);
            return TextButton(
              onPressed: _load,
              child: Text(
                context.tr(
                  'ຊື່ໂຫຼດບໍ່ໄດ້ · ລອງຄືນ',
                  'Name unavailable · Retry',
                  'โหลดชื่อไม่ได้ · ลองอีกครั้ง',
                ),
              ),
            );
          },
        ),
    ],
  );
}
