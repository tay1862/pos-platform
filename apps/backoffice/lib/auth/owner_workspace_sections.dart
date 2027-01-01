import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

enum _Section { catalog, production, branch }

/// Presentation-only navigation within an already selected Owner workspace.
/// Reader availability determines which existing panels can be presented.
class OwnerWorkspaceSections extends StatefulWidget {
  const OwnerWorkspaceSections({
    super.key,
    this.catalog,
    this.production = const [],
    this.branch = const [],
  });
  final Widget? catalog;
  final List<Widget> production, branch;

  @override
  State<OwnerWorkspaceSections> createState() => _OwnerWorkspaceSectionsState();
}

class _OwnerWorkspaceSectionsState extends State<OwnerWorkspaceSections> {
  _Section? _selected;
  List<_Section> get _available => [
    if (widget.catalog != null) _Section.catalog,
    if (widget.production.isNotEmpty) _Section.production,
    if (widget.branch.isNotEmpty) _Section.branch,
  ];
  @override
  void didUpdateWidget(OwnerWorkspaceSections oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_available.contains(_selected)) _selected = null;
  }

  String _label(BuildContext context, _Section section) => switch (section) {
    _Section.catalog => context.tr('ເມນູສິນຄ້າ', 'Catalog', 'แคตตาล็อก'),
    _Section.production => context.tr(
      'ຈຸດປຸງອາຫານ',
      'Production',
      'จุดผลิตอาหาร',
    ),
    _Section.branch => context.tr(
      'ຈັດການສາຂາ',
      'Branch management',
      'จัดการสาขา',
    ),
  };
  IconData _icon(_Section section) => switch (section) {
    _Section.catalog => Icons.inventory_2_outlined,
    _Section.production => Icons.restaurant,
    _Section.branch => Icons.store_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final available = _available;
    if (available.isEmpty) return const SizedBox.shrink();
    final selected = available.contains(_selected)
        ? _selected!
        : available.first;
    final catalogVisible = selected == _Section.catalog;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: PosSpace.sm,
      children: [
        if (available.length > 1)
          Wrap(
            spacing: PosSpace.sm,
            runSpacing: PosCompact.gap,
            children: [
              for (final section in available)
                Semantics(
                  selected: selected == section,
                  child: PosButton(
                    _label(context, section),
                    icon: _icon(section),
                    kind: selected == section
                        ? PosButtonKind.primary
                        : PosButtonKind.secondary,
                    onPressed: () {
                      if (selected == section) return;
                      FocusScope.of(context).unfocus();
                      setState(() => _selected = section);
                    },
                  ),
                ),
            ],
          ),
        // Keep Catalog state alive (including local drafts and saved filters)
        // but hide layout, semantics, focus and animated tickers when away.
        if (widget.catalog case final catalog?)
          Offstage(
            offstage: !catalogVisible,
            child: ExcludeFocus(
              excluding: !catalogVisible,
              child: ExcludeSemantics(
                excluding: !catalogVisible,
                child: TickerMode(enabled: catalogVisible, child: catalog),
              ),
            ),
          ),
        // Management readers are lazy panels; leaving their section removes
        // the subtree and its pending display interest.
        if (selected == _Section.production)
          Column(
            key: const ValueKey(_Section.production),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: PosSpace.sm,
            children: widget.production,
          ),
        if (selected == _Section.branch)
          Column(
            key: const ValueKey(_Section.branch),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: PosSpace.sm,
            children: widget.branch,
          ),
      ],
    );
  }
}
