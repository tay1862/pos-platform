import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import '../stations/owner_station_inventory.dart';
import '../stations/owner_station_routes.dart';
import 'owner_product_basic_draft.dart';

typedef ProductStationInputs = ({
  List<ConfiguredRoute> routes,
  List<StationInventoryRow> stations,
});

class OwnerProductStationDraft extends StatelessWidget {
  const OwnerProductStationDraft({
    super.key,
    required this.productId,
    required this.categoryId,
    required this.request,
    required this.proposal,
    required this.review,
    required this.load,
    required this.onChanged,
  });

  final String productId, categoryId;
  final Future<ProductStationInputs?>? request;
  final ProductStationDraft? proposal;
  final bool review;
  final VoidCallback load;
  final ValueChanged<ProductStationDraft?> onChanged;

  String _inherit(BuildContext context) => context.tr(
    'ໃຊ້ເສັ້ນທາງຕາມໝວດໝູ່',
    'Inherit selected category',
    'ใช้เส้นทางตามหมวดหมู่',
  );

  String _noProduction(BuildContext context) =>
      context.tr('ບໍ່ຕ້ອງຜະລິດ', 'No production', 'ไม่ต้องผลิต');

  String _routeLabel(BuildContext context, ConfiguredRoute? route) {
    final station = route?.stationName ?? route?.stationId ?? '—';
    return switch (route?.kind) {
      null => context.tr(
        'ຍັງບໍ່ມີເສັ້ນທາງ',
        'No configured route',
        'ยังไม่มีเส้นทาง',
      ),
      ConfiguredRouteKind.inheritCategory => _inherit(context),
      ConfiguredRouteKind.noProduction => _noProduction(context),
      ConfiguredRouteKind.station => station,
      ConfiguredRouteKind.inactiveStation =>
        '$station · ${context.tr('ປິດໃຊ້', 'Inactive station', 'สถานีปิดใช้งาน')}',
      ConfiguredRouteKind.unresolvedStation =>
        '$station · ${context.tr('ບໍ່ພົບສະຖານີ', 'Station unavailable', 'ไม่พบสถานี')}',
    };
  }

  ProductStationDraft? _asChoice(ConfiguredRoute? route) {
    final mode = switch (route?.kind) {
      null => null,
      ConfiguredRouteKind.inheritCategory => ProductStationMode.inheritCategory,
      ConfiguredRouteKind.noProduction => ProductStationMode.noProduction,
      _ => ProductStationMode.station,
    };
    return mode == null ? null : (mode: mode, stationId: route?.stationId);
  }

  @override
  Widget build(BuildContext context) {
    final title = context.tr(
      'ຮ່າງເສັ້ນທາງສະຖານີ',
      'Station route draft',
      'ฉบับร่างเส้นทางสถานี',
    );
    if (request == null) {
      return PosButton(
        title,
        key: const ValueKey('open-product-station-draft'),
        kind: PosButtonKind.secondary,
        onPressed: load,
      );
    }
    return PosPanel(
      padding: const EdgeInsets.all(PosCompact.panel),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: PosSpace.sm,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          Text(
            context.tr(
              'ຮ່າງສະເພາະໜ້ານີ້ · ຍັງບໍ່ບັນທຶກ',
              'Local proposal · Unsaved',
              'ข้อเสนอในหน้านี้ · ยังไม่บันทึก',
            ),
          ),
          FutureBuilder<ProductStationInputs?>(
            future: request,
            builder: (context, snapshot) {
              final ready = snapshot.connectionState == ConnectionState.done;
              final data = ready ? snapshot.data : null;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: PosCompact.gap,
                children: [
                  if (!ready)
                    const LinearProgressIndicator()
                  else if (data == null)
                    PosErrorState(reference: title, retry: load)
                  else
                    _configuration(context, data),
                  if (proposal case final choice?)
                    _proposal(context, choice, data?.stations ?? const []),
                  if (!review && proposal != null)
                    PosButton(
                      context.tr(
                        'ລ້າງຮ່າງເສັ້ນທາງ',
                        'Clear station proposal',
                        'ล้างข้อเสนอเส้นทาง',
                      ),
                      key: const ValueKey('clear-product-station-draft'),
                      kind: PosButtonKind.tertiary,
                      onPressed: () => onChanged(null),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _configuration(BuildContext context, ProductStationInputs data) {
    ConfiguredRoute? product, category;
    for (final route in data.routes) {
      if (route.target == RouteTargetKind.product && route.id == productId) {
        product = route;
      } else if (route.target == RouteTargetKind.category &&
          route.id == categoryId) {
        category = route;
      }
    }
    final baseline = _asChoice(product);
    final label = context.tr(
      'ເລືອກເສັ້ນທາງຮ່າງ',
      'Choose draft route',
      'เลือกเส้นทางฉบับร่าง',
    );
    final choices = <ProductStationDraft, String>{
      (mode: ProductStationMode.inheritCategory, stationId: null): _inherit(
        context,
      ),
      (mode: ProductStationMode.noProduction, stationId: null): _noProduction(
        context,
      ),
      for (final station in data.stations)
        if (station.active)
          (mode: ProductStationMode.station, stationId: station.id):
              station.name,
    };
    final largeText = PosCompact.largeText(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: PosCompact.gap,
      children: [
        Text(
          '${context.tr('ເສັ້ນທາງສິນຄ້າປັດຈຸບັນ', 'Current product configuration', 'การตั้งค่าสินค้าปัจจุบัน')}: ${_routeLabel(context, product)}',
          key: const ValueKey('product-station-baseline'),
        ),
        Text(
          '${context.tr('ເສັ້ນທາງໝວດທີ່ເລືອກ', 'Selected category route', 'เส้นทางหมวดหมู่ที่เลือก')}: ${_routeLabel(context, category)}',
          key: const ValueKey('product-station-category'),
        ),
        if (!review)
          Semantics(
            container: true,
            label: label,
            child: DropdownButton<ProductStationDraft>(
              key: const ValueKey('product-station-choice'),
              isExpanded: true,
              itemHeight: largeText ? null : PosLayout.target,
              hint: ExcludeSemantics(child: Text(label)),
              value: choices.containsKey(proposal) ? proposal : null,
              items: [
                for (final entry in choices.entries)
                  DropdownMenuItem(
                    value: entry.key,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: PosLayout.target,
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        heightFactor: 1,
                        child: Text(
                          entry.value,
                          overflow: largeText ? null : TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
              ],
              onChanged: (value) {
                if (value != null) onChanged(value == baseline ? null : value);
              },
            ),
          ),
      ],
    );
  }

  Widget _proposal(
    BuildContext context,
    ProductStationDraft choice,
    List<StationInventoryRow> stations,
  ) {
    StationInventoryRow? station;
    for (final row in stations) {
      if (row.id == choice.stationId) {
        station = row;
        break;
      }
    }
    final label = switch (choice.mode) {
      ProductStationMode.inheritCategory => _inherit(context),
      ProductStationMode.noProduction => _noProduction(context),
      ProductStationMode.station => station?.name ?? choice.stationId ?? '—',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${context.tr('ຮ່າງທີ່ເລືອກ', 'Proposed route', 'เส้นทางที่เสนอ')}: $label',
          key: const ValueKey('product-station-proposal'),
        ),
        if (choice.mode == ProductStationMode.station &&
            station?.active != true)
          Text(
            context.tr(
              'ສະຖານີນີ້ຢືນຢັນບໍ່ໄດ້ວ່າເປີດໃຊ້ຢູ່',
              'This station is not confirmed active',
              'ยังยืนยันไม่ได้ว่าสถานีนี้เปิดใช้งาน',
            ),
          ),
      ],
    );
  }
}
