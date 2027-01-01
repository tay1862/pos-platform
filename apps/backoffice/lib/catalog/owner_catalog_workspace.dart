import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import '../auth/owner_gateway.dart';
import '../products/owner_product_catalog.dart';
import '../products/owner_products.dart';
import 'owner_catalog_configuration.dart';
import 'owner_catalog_drafts.dart';
import 'owner_category_draft_form.dart';
import 'owner_modifier_draft_form.dart';

/// Scope-keyed navigation keeps the product list mounted during inspection.
class OwnerCatalogWorkspace extends StatefulWidget {
  const OwnerCatalogWorkspace({
    super.key,
    required this.scope,
    required this.reader,
    this.branchLabel,
    this.businessLabel,
  });

  final StoreRef scope;
  final OwnerProductReader reader;
  final String? branchLabel;
  final String? businessLabel;

  @override
  State<OwnerCatalogWorkspace> createState() => _OwnerCatalogWorkspaceState();
}

class _OwnerCatalogWorkspaceState extends State<OwnerCatalogWorkspace> {
  CatalogConfigurationKind? _kind;
  Future<String?>? _businessName;
  final _categoryDrafts = <String, CategoryFormDraft>{};
  final _modifierDrafts = <String, ModifierGroupFormDraft>{};

  @override
  void didUpdateWidget(OwnerCatalogWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope || oldWidget.reader != widget.reader) {
      _kind = null;
      _businessName = null;
      _categoryDrafts.clear();
      _modifierDrafts.clear();
    }
    if (oldWidget.businessLabel != widget.businessLabel) {
      _businessName = null;
      if (_kind != null) _startBusinessName();
    }
  }

  void _startBusinessName() {
    final reader = widget.reader;
    if (widget.businessLabel == null &&
        _businessName == null &&
        reader is OwnerGateway) {
      _businessName = _resolveBusinessName(
        reader as OwnerGateway,
        widget.scope,
      );
    }
  }

  // Display-only lookup. The confirmed workspace remains authoritative.
  Future<String?> _resolveBusinessName(
    OwnerGateway reader,
    StoreRef scope,
  ) async {
    String? after;
    final seen = <String>{};
    try {
      for (var page = 0; page < 20; page++) {
        final result = await reader.businesses(after: after);
        if (!mounted ||
            widget.scope != scope ||
            !identical(widget.reader, reader) ||
            widget.businessLabel != null) {
          return null;
        }
        for (final business in result.items) {
          if (business.id == scope.tenantId &&
              business.name.trim().isNotEmpty) {
            return business.name;
          }
        }
        after = result.next;
        if (after == null || !seen.add(after)) break;
      }
    } catch (_) {
      // The draft remains usable with an explicit ID fallback.
    }
    return null;
  }

  String _businessLabel(BuildContext context, AsyncSnapshot<String?> snapshot) {
    if (widget.businessLabel case final label?) return label;
    if (snapshot.connectionState == ConnectionState.done &&
        snapshot.data != null) {
      return snapshot.data!;
    }
    final id = widget.scope.tenantId;
    if (snapshot.connectionState == ConnectionState.waiting) {
      return context.tr(
        'ກຳລັງໂຫຼດຊື່ · ID $id',
        'Loading name · ID $id',
        'กำลังโหลดชื่อ · ID $id',
      );
    }
    return context.tr(
      'ບໍ່ພົບຊື່ · ID $id',
      'Name unavailable · ID $id',
      'ไม่พบชื่อ · ID $id',
    );
  }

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
          FutureBuilder<String?>(
            key: ValueKey(widget.scope),
            future: _businessName,
            builder: (context, snapshot) {
              final attempted = _businessName;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.businessLabel == null &&
                      attempted != null &&
                      snapshot.connectionState == ConnectionState.done &&
                      snapshot.data == null) ...[
                    PosButton(
                      context.tr(
                        'ລອງໂຫຼດຊື່ທຸລະກິດຄືນ',
                        'Retry business name',
                        'ลองโหลดชื่อธุรกิจอีกครั้ง',
                      ),
                      key: const ValueKey('retry-catalog-business-name'),
                      kind: PosButtonKind.secondary,
                      onPressed: () {
                        if (!identical(_businessName, attempted)) return;
                        setState(() {
                          _businessName = null;
                          _startBusinessName();
                        });
                      },
                    ),
                    const SizedBox(height: PosSpace.sm),
                  ],
                  OwnerCatalogConfigurationPanel(
                    key: ValueKey((widget.scope, kind)),
                    kind: kind,
                    reader: configuration as OwnerCatalogConfigurationReader,
                    scope: widget.scope,
                    businessLabel: _businessLabel(context, snapshot),
                    categoryDrafts: _categoryDrafts,
                    modifierDrafts: _modifierDrafts,
                  ),
                ],
              );
            },
          ),
      ],
    );
  }

  Widget _section(String title, CatalogConfigurationKind? kind) => Semantics(
    selected: _kind == kind,
    child: PosButton(
      title,
      kind: _kind == kind ? PosButtonKind.primary : PosButtonKind.secondary,
      onPressed: _kind == kind
          ? null
          : () => setState(() {
              _kind = kind;
              if (kind != null) _startBusinessName();
            }),
    ),
  );
}

/// Reads the actual catalog; edit drafts remain local to the selected workspace.
class OwnerCatalogConfigurationPanel extends StatefulWidget {
  const OwnerCatalogConfigurationPanel({
    super.key,
    required this.kind,
    required this.reader,
    required this.scope,
    required this.businessLabel,
    required this.categoryDrafts,
    required this.modifierDrafts,
  });

  final CatalogConfigurationKind kind;
  final OwnerCatalogConfigurationReader reader;
  final StoreRef scope;
  final String businessLabel;
  final Map<String, CategoryFormDraft> categoryDrafts;
  final Map<String, ModifierGroupFormDraft> modifierDrafts;

  @override
  State<OwnerCatalogConfigurationPanel> createState() =>
      _OwnerCatalogConfigurationPanelState();
}

class _OwnerCatalogConfigurationPanelState
    extends State<OwnerCatalogConfigurationPanel> {
  final _cursors = <String?>[null];
  CatalogConfigurationRecord? _editing;
  int _nextOption = 0;
  late int _limit = widget.kind == CatalogConfigurationKind.categories ? 25 : 5;
  late Future<CatalogConfigurationPage?> _request = _read();

  Future<CatalogConfigurationPage?> _read() async {
    // Observe a fast failure before the next rebuilt FutureBuilder subscribes.
    // Null represents a failed read, never an empty successful page.
    try {
      return await widget.reader.readCatalogConfiguration(
        widget.kind,
        after: _cursors.last,
        limit: _limit,
      );
    } catch (_) {
      return null;
    }
  }

  void _refresh() {
    final request = _read();
    setState(() {
      _request = request;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_editing case final record?) {
      return _editor(context, record);
    }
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
          Text(
            context.tr(
              'ເປີດແບບຮ່າງໄດ້ · ບໍ່ບັນທຶກເຂົ້າເຊີບເວີ',
              'Open local drafts · no server save',
              'เปิดฉบับร่างได้ · ไม่บันทึกเข้าเซิร์ฟเวอร์',
            ),
          ),
          const SizedBox(height: PosSpace.sm),
          FutureBuilder<CatalogConfigurationPage?>(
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

  void _openCategory(CategorySettings record) {
    widget.categoryDrafts.putIfAbsent(
      record.id,
      () => CategoryFormDraft.fromExisting(widget.scope, record),
    );
    setState(() => _editing = record);
  }

  void _openModifier(ModifierGroupSettings record) {
    widget.modifierDrafts.putIfAbsent(
      record.id,
      () => ModifierGroupFormDraft.fromExisting(widget.scope, record),
    );
    setState(() => _editing = record);
  }

  void _addOption(String id) {
    final draft = widget.modifierDrafts[id]!;
    String optionId;
    do {
      // Workspace-only identifier. Never serialized or sent to the API.
      optionId = 'local-option-${_nextOption++}';
    } while (draft.options.any((option) => option.id == optionId) ||
        (draft.original?.options.any((option) => option.id == optionId) ??
            false));
    final next = draft.appendNewOption(
      ModifierOptionFormDraft(
        id: optionId,
        name: '',
        priceDeltaText: '0',
        active: true,
      ),
    );
    if (next != null) {
      setState(() => widget.modifierDrafts[id] = next);
    }
  }

  Future<void> _discard(CatalogConfigurationRecord record) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(
          dialog.tr('ລຶບແບບຮ່າງ?', 'Discard local draft?', 'ทิ้งฉบับร่าง?'),
        ),
        content: Text(
          dialog.tr(
            'ລຶບສະເພາະແບບຮ່າງນີ້ · ບໍ່ປ່ຽນຂໍ້ມູນໃນເຊີບເວີ',
            'Discard only this local draft. Server data is unchanged.',
            'ทิ้งเฉพาะฉบับร่างนี้ ข้อมูลเซิร์ฟเวอร์ไม่เปลี่ยน',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: Text(dialog.tr('ຍົກເລີກ', 'Cancel', 'ยกเลิก')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(
              dialog.tr('ລຶບແບບຮ່າງ', 'Discard draft', 'ทิ้งฉบับร่าง'),
            ),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || _editing != record) return;
    setState(() {
      switch (record) {
        case CategorySettings category:
          widget.categoryDrafts.remove(category.id);
        case ModifierGroupSettings group:
          widget.modifierDrafts.remove(group.id);
      }
      _editing = null;
    });
  }

  Widget _editor(BuildContext context, CatalogConfigurationRecord record) {
    final expectedVersion = switch (record) {
      final CategorySettings category =>
        widget.categoryDrafts[category.id]!.expectedVersion,
      final ModifierGroupSettings group =>
        widget.modifierDrafts[group.id]!.expectedVersion,
    };
    final currentVersion = switch (record) {
      final CategorySettings category => category.version,
      final ModifierGroupSettings group => group.version,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PosButton(
          context.tr('ກັບຫາລາຍການ', 'Back to configuration', 'กลับไปรายการ'),
          kind: PosButtonKind.secondary,
          onPressed: () => setState(() => _editing = null),
        ),
        const SizedBox(height: PosSpace.sm),
        PosButton(
          context.tr('ລຶບແບບຮ່າງ', 'Discard draft', 'ทิ้งฉบับร่าง'),
          key: const ValueKey('configuration-discard-draft'),
          kind: PosButtonKind.secondary,
          onPressed: () => _discard(record),
        ),
        const SizedBox(height: PosSpace.sm),
        Text(
          context.tr(
            'ແບບຮ່າງຄ້າງໄວ້ໃນສາຂານີ້ · ອອກຈາກສາຂາແລ້ວຈະຫາຍ',
            'Drafts stay in this workspace only and are discarded on changing branch or leaving.',
            'ฉบับร่างอยู่ในพื้นที่นี้เท่านั้นและจะหายเมื่อเปลี่ยนสาขาหรือออก',
          ),
        ),
        if (expectedVersion != currentVersion)
          Text(
            context.tr(
              'ຂໍ້ມູນໃນເຊີບເວີປ່ຽນແລ້ວ · ແບບຮ່າງເດີມຍັງຄົງຢູ່',
              'The server record changed. Your original draft is retained.',
              'ข้อมูลบนเซิร์ฟเวอร์เปลี่ยนแล้ว ฉบับร่างเดิมยังคงอยู่',
            ),
            key: const ValueKey('configuration-draft-stale'),
          ),
        const SizedBox(height: PosSpace.sm),
        switch (record) {
          final CategorySettings category => OwnerCategoryDraftForm(
            key: ValueKey(('category-draft', category.id)),
            draft: widget.categoryDrafts[category.id]!,
            businessLabel: widget.businessLabel,
            onChanged: (draft) =>
                setState(() => widget.categoryDrafts[category.id] = draft),
          ),
          final ModifierGroupSettings group => OwnerModifierDraftForm(
            key: ValueKey(('modifier-draft', group.id)),
            draft: widget.modifierDrafts[group.id]!,
            businessLabel: widget.businessLabel,
            onChanged: (draft) =>
                setState(() => widget.modifierDrafts[group.id] = draft),
            onAddOption: () => _addOption(group.id),
          ),
        },
      ],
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
          const SizedBox(height: PosSpace.sm),
          PosButton(
            context.tr(
              'ຮ່າງແກ້ໄຂໝວດ',
              'Edit category draft',
              'แก้ไขฉบับร่างหมวด',
            ),
            key: ValueKey(('open-category-draft', category.id)),
            kind: PosButtonKind.secondary,
            onPressed: () => _openCategory(category),
          ),
        ],
      ),
    ),
  );

  Widget _group(BuildContext context, ModifierGroupSettings group) =>
      _ModifierGroupCard(
        key: ValueKey((group.id, group.version)),
        group: group,
        openDraft: () => _openModifier(group),
      );
}

class _ModifierGroupCard extends StatefulWidget {
  const _ModifierGroupCard({
    super.key,
    required this.group,
    required this.openDraft,
  });
  final ModifierGroupSettings group;
  final VoidCallback openDraft;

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
            const SizedBox(height: PosSpace.sm),
            PosButton(
              context.tr(
                'ຮ່າງແກ້ໄຂກຸ່ມ',
                'Edit group draft',
                'แก้ไขฉบับร่างกลุ่ม',
              ),
              key: ValueKey(('open-modifier-draft', group.id)),
              kind: PosButtonKind.secondary,
              onPressed: widget.openDraft,
            ),
          ],
        ),
      ),
    );
  }
}
