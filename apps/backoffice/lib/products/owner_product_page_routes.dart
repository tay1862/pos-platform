import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import 'owner_product_catalog.dart';
import 'owner_product_route.dart';

/// The page object is replaced on query/refresh. Parent keys this panel by
/// page, reader and selected scope; it never shows a previous page's results.
class OwnerProductPageRoutes extends StatefulWidget {
  const OwnerProductPageRoutes({
    super.key,
    required this.page,
    required this.reader,
  });
  final ProductPage page;
  final OwnerProductPageRouteReader reader;
  @override
  State<OwnerProductPageRoutes> createState() => _OwnerProductPageRoutesState();
}

class _OwnerProductPageRoutesState extends State<OwnerProductPageRoutes> {
  bool _open = false;
  @override
  void didUpdateWidget(OwnerProductPageRoutes oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.page, widget.page) ||
        !identical(oldWidget.reader, widget.reader)) {
      _open = false;
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      OutlinedButton.icon(
        onPressed: () => setState(() => _open = !_open),
        icon: Icon(_open ? Icons.expand_less : Icons.alt_route),
        label: Text(
          _open
              ? context.tr(
                  'ປິດກວດເສັ້ນທາງໜ້ານີ້',
                  'Close page route check',
                  'ปิดตรวจเส้นทางหน้านี้',
                )
              : context.tr(
                  'ກວດເສັ້ນທາງສິນຄ້າໜ້ານີ້',
                  'Check routes on this page',
                  'ตรวจเส้นทางสินค้าหน้านี้',
                ),
        ),
      ),
      if (_open) ...[
        const SizedBox(height: PosCompact.gap),
        _Coverage(page: widget.page, reader: widget.reader),
      ],
    ],
  );
}

class _Coverage extends StatefulWidget {
  const _Coverage({required this.page, required this.reader});
  final ProductPage page;
  final OwnerProductPageRouteReader reader;
  @override
  State<_Coverage> createState() => _CoverageState();
}

class _CoverageState extends State<_Coverage> {
  late Future<Map<String, ProductRoutePreview>?> _request = _read();
  bool _problemsOnly = false;
  int _page = 0;
  static const _size = 10;
  bool _needsAttention(ProductRoutePreview route) =>
      route.state == ProductRouteState.unconfigured ||
      route.state == ProductRouteState.inactiveStation;

  Future<Map<String, ProductRoutePreview>?> _read() async {
    try {
      final rows = widget.page.items;
      final result = await widget.reader.readProductPageRoutes([
        for (final row in rows) (productId: row.id, categoryId: row.category),
      ]);
      if (result.length != rows.length ||
          rows.any((row) => !result.containsKey(row.id)) ||
          result.values.any(
            (route) =>
                (route.state == ProductRouteState.station ||
                    route.state == ProductRouteState.inactiveStation) &&
                (route.stationName == null ||
                    route.stationName!.trim().isEmpty),
          )) {
        return null;
      }
      return result;
    } catch (_) {
      return null;
    }
  }

  void _refresh() {
    final read = _read();
    setState(() {
      _request = read;
      _page = 0;
      _problemsOnly = false;
    });
  }

  String _source(BuildContext context, ProductRouteSource source) =>
      switch (source) {
        ProductRouteSource.product => context.tr(
          'ກຳນົດສະເພາະສິນຄ້າ',
          'Product override',
          'กำหนดเฉพาะสินค้า',
        ),
        ProductRouteSource.category => context.tr(
          'ຕາມໝວດ',
          'Category route',
          'เส้นทางหมวดหมู่',
        ),
        ProductRouteSource.missing => context.tr(
          'ບໍ່ມີເສັ້ນທາງ',
          'No saved route',
          'ไม่มีเส้นทางที่บันทึก',
        ),
      };
  String _state(BuildContext context, ProductRoutePreview route) =>
      switch (route.state) {
        ProductRouteState.station => route.stationName!,
        ProductRouteState.noProduction => context.tr(
          'ບໍ່ສົ່ງຜະລິດ',
          'No production',
          'ไม่ส่งผลิต',
        ),
        ProductRouteState.unconfigured => context.tr(
          'ບໍ່ມີຈຸດປຸງທີ່ໃຊ້ໄດ້',
          'Unconfigured destination',
          'ยังไม่มีปลายทางที่ใช้ได้',
        ),
        ProductRouteState.inactiveStation => context.tr(
          'ຈຸດປຸງປິດໃຊ້ · ${route.stationName}',
          'Inactive station · ${route.stationName}',
          'สถานีปิดใช้งาน · ${route.stationName}',
        ),
      };

  @override
  Widget build(BuildContext context) {
    final title = context.tr(
      'ກວດເສັ້ນທາງສະເພາະໜ້ານີ້',
      'Current product page route check',
      'ตรวจเส้นทางเฉพาะหน้าสินค้านี้',
    );
    return PosPanel(
      padding: const EdgeInsets.all(PosCompact.panel),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: PosCompact.gap,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          Text(
            context.tr(
              'ອ່ານການຕັ້ງຄ່າແຍກຈາກລາຍການສິນຄ້າ. ບໍ່ແມ່ນການຢືນຢັນຂາຍ ຫຼືທຸກເມນູ.',
              'Separate configuration read for loaded products only; not sale validation or the full catalog.',
              'อ่านการตั้งค่าแยกเฉพาะสินค้าที่โหลด ไม่ใช่การยืนยันการขายหรือสินค้าทั้งหมด',
            ),
          ),
          FutureBuilder<Map<String, ProductRoutePreview>?>(
            future: _request,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const LinearProgressIndicator();
              }
              final routes = snapshot.data;
              if (routes == null) {
                return PosErrorState(reference: title, retry: _refresh);
              }
              final attention = widget.page.items
                  .where((row) => _needsAttention(routes[row.id]!))
                  .length;
              final rows = widget.page.items
                  .where(
                    (row) => !_problemsOnly || _needsAttention(routes[row.id]!),
                  )
                  .toList();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: PosCompact.gap,
                children: [
                  Text(
                    context.tr(
                      '${widget.page.items.length} ສິນຄ້າ · $attention ຕ້ອງກວດ',
                      '${widget.page.items.length} products · $attention need attention',
                      '${widget.page.items.length} สินค้า · $attention ต้องตรวจสอบ',
                    ),
                  ),
                  Wrap(
                    spacing: PosSpace.sm,
                    runSpacing: PosCompact.gap,
                    children: [
                      PosButton(
                        context.tr(
                          'ໂຫຼດການກວດຄືນ',
                          'Refresh route check',
                          'โหลดการตรวจใหม่',
                        ),
                        kind: PosButtonKind.secondary,
                        onPressed: _refresh,
                      ),
                      PosButton(
                        _problemsOnly
                            ? context.tr(
                                'ສະແດງການກວດທັງໝົດ',
                                'Show all checks',
                                'แสดงการตรวจทั้งหมด',
                              )
                            : context.tr(
                                'ສະເພາະອັນທີ່ຕ້ອງກວດ',
                                'Needs attention only',
                                'เฉพาะที่ต้องตรวจสอบ',
                              ),
                        kind: PosButtonKind.secondary,
                        onPressed: () => setState(() {
                          _problemsOnly = !_problemsOnly;
                          _page = 0;
                        }),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: PosSpace.sm,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      TextButton(
                        onPressed: _page == 0
                            ? null
                            : () => setState(() => _page--),
                        child: Text(
                          context.tr('ກ່ອນໜ້າ', 'Previous checks', 'ก่อนหน้า'),
                        ),
                      ),
                      Text('${_page + 1} · ${rows.length}'),
                      TextButton(
                        onPressed: (_page + 1) * _size >= rows.length
                            ? null
                            : () => setState(() => _page++),
                        child: Text(
                          context.tr('ຕໍ່ໄປ', 'Next checks', 'ถัดไป'),
                        ),
                      ),
                    ],
                  ),
                  if (rows.isEmpty)
                    Text(
                      context.tr(
                        'ບໍ່ມີລາຍການຕາມຕົວກອງ',
                        'No matching products on this page',
                        'ไม่มีสินค้าตรงตัวกรองในหน้านี้',
                      ),
                    ),
                  for (final row in rows.skip(_page * _size).take(_size)) ...[
                    const Divider(),
                    Text(
                      row.name,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Wrap(
                      spacing: PosSpace.sm,
                      runSpacing: PosCompact.gap,
                      children: [
                        PosStatusChip(
                          _state(context, routes[row.id]!),
                          _needsAttention(routes[row.id]!)
                              ? PosTone.warning
                              : PosTone.info,
                        ),
                        Text(_source(context, routes[row.id]!.source)),
                        if (routes[row.id]!.version case final version?)
                          Text(
                            context.tr(
                              'ເວີຊັນ $version',
                              'Version $version',
                              'เวอร์ชัน $version',
                            ),
                          ),
                      ],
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
