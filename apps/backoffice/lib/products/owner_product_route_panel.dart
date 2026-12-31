import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import 'owner_product_route.dart';

/// Opens the current read-only route on demand; no catalog-wide background read.
class OwnerProductRoutePanel extends StatefulWidget {
  const OwnerProductRoutePanel({
    super.key,
    required this.reader,
    required this.productId,
    required this.categoryId,
  });

  final OwnerProductRouteReader reader;
  final String productId, categoryId;

  @override
  State<OwnerProductRoutePanel> createState() => _OwnerProductRoutePanelState();
}

class _OwnerProductRoutePanelState extends State<OwnerProductRoutePanel> {
  Future<ProductRoutePreview?>? _request;

  // Observe the failure immediately, before the next widget frame attaches
  // its FutureBuilder. Null represents a failed read, never a missing route
  // (the adapter returns an explicit unconfigured preview for that case).
  Future<ProductRoutePreview?> _readRoute() async {
    try {
      return await widget.reader.readProductRoute(
        widget.productId,
        widget.categoryId,
      );
    } catch (_) {
      return null;
    }
  }

  void _load() {
    final request = _readRoute();
    setState(() {
      _request = request;
    });
  }

  @override
  Widget build(BuildContext context) {
    final request = _request;
    return PosPanel(
      padding: const EdgeInsets.all(PosCompact.panel),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr('ຈຸດຜະລິດ', 'Production destination', 'จุดผลิต'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Text(
            context.tr(
              'ການຕັ້ງຄ່າສາຂາປັດຈຸບັນ · ອ່ານຢ່າງດຽວ',
              'Current branch configuration · read only',
              'การตั้งค่าสาขาปัจจุบัน · อ่านอย่างเดียว',
            ),
          ),
          Text(
            context.tr(
              'ອີງຕາມເມນູທີ່ໂຫຼດໄວ້ · ລະບົບກຳນົດຈຸດຜະລິດເມື່ອສັ່ງ',
              'Based on the loaded product · the server decides when ordered',
              'อิงสินค้าที่โหลดไว้ · ระบบกำหนดจุดผลิตเมื่อสั่ง',
            ),
          ),
          if (request == null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: PosButton(
                context.tr('ເບິ່ງຈຸດຜະລິດ', 'View destination', 'ดูจุดผลิต'),
                kind: PosButtonKind.secondary,
                onPressed: _load,
              ),
            )
          else
            FutureBuilder<ProductRoutePreview?>(
              future: request,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const LinearProgressIndicator();
                }
                if (snapshot.data case final route?) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: PosSpace.sm),
                      Text(switch (route.source) {
                        ProductRouteSource.product => context.tr(
                          'ກຳນົດຕາມເມນູ',
                          'Product override',
                          'กำหนดตามสินค้า',
                        ),
                        ProductRouteSource.category => context.tr(
                          'ຕາມໝວດໝູ່',
                          'Category default',
                          'ตามหมวดหมู่',
                        ),
                        ProductRouteSource.missing => context.tr(
                          'ບໍ່ມີການຕັ້ງຄ່າ',
                          'No route configured',
                          'ยังไม่ได้ตั้งค่า',
                        ),
                      }),
                      PosStatusChip(
                        switch (route.state) {
                          ProductRouteState.station => route.stationName!,
                          ProductRouteState.noProduction => context.tr(
                            'ບໍ່ຕ້ອງຜະລິດ',
                            'No production required',
                            'ไม่ต้องผลิต',
                          ),
                          ProductRouteState.unconfigured => context.tr(
                            'ບໍ່ພົບຈຸດຜະລິດ',
                            'Destination unresolved',
                            'ไม่พบจุดผลิต',
                          ),
                          ProductRouteState.inactiveStation => context.tr(
                            'ຈຸດຜະລິດປິດໃຊ້ງານ',
                            'Inactive destination',
                            'จุดผลิตปิดใช้งาน',
                          ),
                        },
                        switch (route.state) {
                          ProductRouteState.station => PosTone.success,
                          ProductRouteState.noProduction => PosTone.info,
                          _ => PosTone.warning,
                        },
                      ),
                      if (route.state == ProductRouteState.inactiveStation)
                        Text(route.stationName!),
                      if (route.state == ProductRouteState.unconfigured &&
                          route.stationId != null)
                        Text(route.stationId!),
                      if (route.version case final version?)
                        Text(
                          '${context.tr('ສະບັບ', 'Version', 'รุ่น')}: $version',
                        ),
                      PosButton(
                        context.tr(
                          'ໂຫຼດຈຸດຜະລິດຄືນ',
                          'Refresh destination',
                          'โหลดจุดผลิตใหม่',
                        ),
                        kind: PosButtonKind.secondary,
                        onPressed: _load,
                      ),
                    ],
                  );
                }
                return PosErrorState(
                  reference: context.tr(
                    'ຈຸດຜະລິດ',
                    'Production destination',
                    'จุดผลิต',
                  ),
                  retry: _load,
                );
              },
            ),
        ],
      ),
    );
  }
}
