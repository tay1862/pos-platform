import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import '../auth/owner_gateway.dart';
import '../products/owner_product_catalog.dart';
import '../products/owner_products.dart';
import 'owner_catalog_configuration.dart';

/// Scope-keyed navigation keeps the product list mounted during inspection.
class OwnerCatalogWorkspace extends StatefulWidget {
  const OwnerCatalogWorkspace({
    super.key,
    required this.scope,
    required this.reader,
    this.branchLabel,
  });

  final StoreRef scope;
  final OwnerProductReader reader;
  final String? branchLabel;

  @override
  State<OwnerCatalogWorkspace> createState() => _OwnerCatalogWorkspaceState();
}

class _OwnerCatalogWorkspaceState extends State<OwnerCatalogWorkspace> {
  CatalogConfigurationKind? _kind;

  @override
  Widget build(BuildContext context) {
    final configuration = widget.reader;
    if (configuration is! OwnerCatalogConfigurationReader) {
      return OwnerProducts(
        key: ValueKey(widget.scope),
        scope: widget.scope,
        reader: widget.reader,
        branchLabel: widget.branchLabel,
      );
    }
    final kind = _kind;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: PosSpace.sm,
          runSpacing: PosCompact.gap,
          children: [
            _section(context.tr('ສິນຄ້າ', 'Products', 'สินค้า'), null),
            _section(
              context.tr('ໝວດໝູ່', 'Categories', 'หมวดหมู่'),
              CatalogConfigurationKind.categories,
            ),
            _section(
              context.tr('ກຸ່ມຕົວເລືອກ', 'Modifier groups', 'กลุ่มตัวเลือก'),
              CatalogConfigurationKind.modifiers,
            ),
          ],
        ),
        const SizedBox(height: PosSpace.sm),
        Offstage(
          offstage: kind != null,
          child: ExcludeFocus(
            excluding: kind != null,
            child: TickerMode(
              enabled: kind == null,
              child: OwnerProducts(
                key: ValueKey(widget.scope),
                scope: widget.scope,
                reader: widget.reader,
                branchLabel: widget.branchLabel,
              ),
            ),
          ),
        ),
        if (kind != null)
          OwnerCatalogConfigurationPanel(
            key: ValueKey((widget.scope, kind)),
            kind: kind,
            reader: configuration as OwnerCatalogConfigurationReader,
          ),
      ],
    );
  }

  Widget _section(String title, CatalogConfigurationKind? kind) => Semantics(
    selected: _kind == kind,
    child: PosButton(
      title,
      kind: _kind == kind ? PosButtonKind.primary : PosButtonKind.secondary,
      onPressed: _kind == kind ? null : () => setState(() => _kind = kind),
    ),
  );
}

/// Inspection only; editing and reorder are deliberately not exposed here.
class OwnerCatalogConfigurationPanel extends StatefulWidget {
  const OwnerCatalogConfigurationPanel({
    super.key,
    required this.kind,
    required this.reader,
  });

  final CatalogConfigurationKind kind;
  final OwnerCatalogConfigurationReader reader;

  @override
  State<OwnerCatalogConfigurationPanel> createState() =>
      _OwnerCatalogConfigurationPanelState();
}

class _OwnerCatalogConfigurationPanelState
    extends State<OwnerCatalogConfigurationPanel> {
  final _cursors = <String?>[null];
  late int _limit = widget.kind == CatalogConfigurationKind.categories ? 25 : 5;
  late Future<CatalogConfigurationPage> _request = widget.reader
      .readCatalogConfiguration(widget.kind, limit: _limit);

  void _refresh() => setState(() {
    _request = widget.reader.readCatalogConfiguration(
      widget.kind,
      after: _cursors.last,
      limit: _limit,
    );
  });

  @override
  Widget build(BuildContext context) {
    final title = widget.kind == CatalogConfigurationKind.categories
        ? context.tr('ໝວດໝູ່', 'Categories', 'หมวดหมู่')
        : context.tr('ກຸ່ມຕົວເລືອກ', 'Modifier groups', 'กลุ่มตัวเลือก');
    return PosPanel(
      padding: const EdgeInsets.all(PosCompact.panel),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ),
          Text(
            context.tr(
              'ເບິ່ງຂໍ້ມູນຮ່ວມຂອງທຸລະກິດ · ອ່ານຢ່າງດຽວ',
              'Shared business configuration · read-only',
              'ข้อมูลร่วมของธุรกิจ · อ่านอย่างเดียว',
            ),
          ),
          const SizedBox(height: PosSpace.sm),
          FutureBuilder<CatalogConfigurationPage>(
            future: _request,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return Semantics(
                  liveRegion: true,
                  label: context.tr('ກຳລັງໂຫຼດ', 'Loading', 'กำลังโหลด'),
                  child: const LinearProgressIndicator(),
                );
              }
              final page = snapshot.data;
              if (page == null || snapshot.hasError) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PosErrorState(reference: title, retry: _refresh),
                    const SizedBox(height: PosSpace.sm),
                    Wrap(
                      spacing: PosSpace.sm,
                      runSpacing: PosCompact.gap,
                      children: [
                        _previous(context),
                        if (_cursors.length > 1)
                          PosButton(
                            context.tr('ໜ້າທຳອິດ', 'First page', 'หน้าแรก'),
                            kind: PosButtonKind.secondary,
                            onPressed: _restart,
                          ),
                        if (widget.kind == CatalogConfigurationKind.modifiers &&
                            _limit > 1)
                          PosButton(
                            context.tr(
                              'ເລີ່ມໃໝ່ · 1 ກຸ່ມຕໍ່ໜ້າ',
                              'Restart · 1 group per page',
                              'เริ่มใหม่ · 1 กลุ่มต่อหน้า',
                            ),
                            kind: PosButtonKind.secondary,
                            onPressed: () {
                              _limit = 1;
                              _restart();
                            },
                          ),
                      ],
                    ),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (page.items.isEmpty)
                    PosEmptyState(
                      context.tr(
                        'ບໍ່ພົບຂໍ້ມູນ',
                        'No items found',
                        'ไม่พบข้อมูล',
                      ),
                      context.tr(
                        'ໂຫຼດໃໝ່ເພື່ອກວດອີກຄັ້ງ',
                        'Refresh to check again.',
                        'โหลดใหม่เพื่อตรวจสอบ',
                      ),
                    ),
                  for (final record in page.items)
                    switch (record) {
                      final CategorySettings category => _category(
                        context,
                        category,
                      ),
                      final ModifierGroupSettings group => _group(
                        context,
                        group,
                      ),
                    },
                  const SizedBox(height: PosSpace.sm),
                  Wrap(
                    spacing: PosSpace.sm,
                    runSpacing: PosCompact.gap,
                    children: [
                      _previous(context),
                      PosButton(
                        context.tr('ໜ້າຕໍ່ໄປ', 'Next page', 'หน้าถัดไป'),
                        kind: PosButtonKind.secondary,
                        onPressed: page.next == null
                            ? null
                            : () {
                                _cursors.add(page.next);
                                _refresh();
                              },
                      ),
                      PosButton(
                        context.tr('ໂຫຼດໃໝ່', 'Refresh', 'โหลดใหม่'),
                        kind: PosButtonKind.secondary,
                        onPressed: () {
                          _cursors
                            ..clear()
                            ..add(null);
                          _refresh();
                        },
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  void _restart() {
    _cursors
      ..clear()
      ..add(null);
    _refresh();
  }

  Widget _previous(BuildContext context) => PosButton(
    context.tr('ໜ້າກ່ອນ', 'Previous page', 'หน้าก่อนหน้า'),
    kind: PosButtonKind.secondary,
    onPressed: _cursors.length == 1
        ? null
        : () {
            _cursors.removeLast();
            _refresh();
          },
  );

  Widget _category(BuildContext context, CategorySettings category) => Padding(
    key: ValueKey(category.id),
    padding: const EdgeInsets.only(bottom: PosSpace.sm),
    child: PosPanel(
      padding: const EdgeInsets.all(PosCompact.panel),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(category.name, style: Theme.of(context).textTheme.titleMedium),
          Wrap(
            spacing: PosSpace.md,
            runSpacing: PosCompact.gap,
            children: [
              Text(
                context.tr(
                  'ລຳດັບ: ${category.sortOrder}',
                  'Order: ${category.sortOrder}',
                  'ลำดับ: ${category.sortOrder}',
                ),
              ),
              Text(
                category.archived
                    ? context.tr('ເກັບໄວ້', 'Archived', 'เก็บถาวร')
                    : context.tr('ໃຊ້ງານ', 'Active', 'ใช้งาน'),
              ),
              Text(
                context.tr(
                  'ສະບັບ: ${category.version}',
                  'Version: ${category.version}',
                  'รุ่น: ${category.version}',
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _group(BuildContext context, ModifierGroupSettings group) =>
      _ModifierGroupCard(
        key: ValueKey((group.id, group.version)),
        group: group,
      );
}

class _ModifierGroupCard extends StatefulWidget {
  const _ModifierGroupCard({super.key, required this.group});
  final ModifierGroupSettings group;

  @override
  State<_ModifierGroupCard> createState() => _ModifierGroupCardState();
}

class _ModifierGroupCardState extends State<_ModifierGroupCard> {
  int _visible = 0;

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    return Padding(
      padding: const EdgeInsets.only(bottom: PosSpace.sm),
      child: PosPanel(
        padding: const EdgeInsets.all(PosCompact.panel),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(group.name, style: Theme.of(context).textTheme.titleMedium),
            Wrap(
              spacing: PosSpace.md,
              runSpacing: PosCompact.gap,
              children: [
                Text(
                  context.tr(
                    'ເລືອກ ${group.minSelect}–${group.maxSelect}',
                    'Select ${group.minSelect}–${group.maxSelect}',
                    'เลือก ${group.minSelect}–${group.maxSelect}',
                  ),
                ),
                Text(
                  context.tr(
                    '${group.options.length} ຕົວເລືອກ',
                    '${group.options.length} options',
                    '${group.options.length} ตัวเลือก',
                  ),
                ),
                Text(
                  context.tr(
                    'ສະບັບ: ${group.version}',
                    'Version: ${group.version}',
                    'รุ่น: ${group.version}',
                  ),
                ),
              ],
            ),
            for (final option in group.options.take(_visible))
              Padding(
                padding: const EdgeInsets.only(top: PosSpace.sm),
                child: Wrap(
                  spacing: PosSpace.md,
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
            if (_visible < group.options.length)
              TextButton(
                onPressed: () => setState(() => _visible += 10),
                child: Text(
                  context.tr(
                    'ເບິ່ງຕົວເລືອກເພີ່ມ',
                    'Show more options',
                    'ดูตัวเลือกเพิ่ม',
                  ),
                ),
              ),
            if (_visible > 0)
              TextButton(
                onPressed: () => setState(() => _visible = 0),
                child: Text(
                  context.tr('ເຊື່ອງຕົວເລືອກ', 'Hide options', 'ซ่อนตัวเลือก'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
