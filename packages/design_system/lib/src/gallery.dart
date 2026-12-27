import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:pos_localization/pos_localization.dart';

import 'components.dart';
import 'examples.dart';
import 'sales.dart';
import 'tokens.dart';

enum GalleryRole {
  staff((lo: 'ພະນັກງານ', en: 'Staff', th: 'พนักงาน')),
  kitchen((lo: 'ຄົວ', en: 'Kitchen', th: 'ครัว')),
  owner((lo: 'ເຈົ້າຂອງ', en: 'Owner', th: 'เจ้าของ')),
  backOffice((lo: 'ຫ້ອງການ', en: 'Back Office', th: 'สำนักงาน'));

  const GalleryRole(this.label);
  final PosCopy label;
}

enum GalleryPage {
  sell((lo: 'ຂາຍ', en: 'Sell', th: 'ขาย'), LucideIcons.shoppingBasket),
  tickets((
    lo: 'ບິນອໍເດີ',
    en: 'Tickets',
    th: 'บิลออเดอร์',
  ), LucideIcons.ticket),
  orders((lo: 'ອໍເດີ', en: 'Orders', th: 'ออเดอร์'), LucideIcons.chefHat),
  preparing((
    lo: 'ກຳລັງກຽມ',
    en: 'Preparing',
    th: 'กำลังเตรียม',
  ), LucideIcons.timer),
  ready((lo: 'ພ້ອມ', en: 'Ready', th: 'พร้อม'), LucideIcons.circleCheck),
  home((lo: 'ໜ້າຫຼັກ', en: 'Home', th: 'หน้าหลัก'), LucideIcons.house),
  reports((lo: 'ລາຍງານ', en: 'Reports', th: 'รายงาน'), LucideIcons.chartColumn),
  alerts((lo: 'ແຈ້ງເຕືອນ', en: 'Alerts', th: 'แจ้งเตือน'), LucideIcons.bell),
  overview((
    lo: 'ພາບລວມ',
    en: 'Overview',
    th: 'ภาพรวม',
  ), LucideIcons.layoutDashboard),
  catalog((lo: 'ເມນູ', en: 'Catalog', th: 'แค็ตตาล็อก'), LucideIcons.bookOpen),
  operations((
    lo: 'ປະຕິບັດງານ',
    en: 'Operations',
    th: 'การปฏิบัติงาน',
  ), LucideIcons.workflow),
  management((
    lo: 'ບໍລິຫານ',
    en: 'Management',
    th: 'การจัดการ',
  ), LucideIcons.users),
  settings((
    lo: 'ຕັ້ງຄ່າ',
    en: 'Settings',
    th: 'การตั้งค่า',
  ), LucideIcons.settings),
  more((lo: 'ເພີ່ມເຕີມ', en: 'More', th: 'เพิ่มเติม'), LucideIcons.ellipsis);

  const GalleryPage(this.label, this.icon);
  final PosCopy label;
  final IconData icon;
}

enum GalleryState { content, loading, empty, error, stale, denied }

class PosGallery extends StatefulWidget {
  const PosGallery({super.key, this.backOffice = false});
  final bool backOffice;

  @override
  State<PosGallery> createState() => _PosGalleryState();
}

class _PosGalleryState extends State<PosGallery> {
  Locale _locale = const Locale('lo');
  PosBrand _brand = PosBrand.forest;
  bool _dark = false;
  bool _reduceMotion = false;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: widget.backOffice
        ? 'Kanghan Valley Back Office'
        : 'Kanghan Valley POS',
    locale: _locale,
    supportedLocales: PosLocale.supported,
    localizationsDelegates: PosLocale.delegates,
    theme: PosTheme.build(
      _brand,
      _dark ? Brightness.dark : Brightness.light,
      _locale,
    ),
    themeAnimationDuration: _reduceMotion ? Duration.zero : PosLayout.tab,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        disableAnimations:
            _reduceMotion || MediaQuery.disableAnimationsOf(context),
      ),
      child: child!,
    ),
    home: _GalleryShell(
      backOffice: widget.backOffice,
      locale: _locale,
      brand: _brand,
      dark: _dark,
      reduceMotion: _reduceMotion,
      language: (value) => setState(() => _locale = value),
      accent: (value) => setState(() => _brand = value),
      brightness: (value) => setState(() => _dark = value),
      motion: (value) => setState(() => _reduceMotion = value),
    ),
  );
}

class _GalleryShell extends StatefulWidget {
  const _GalleryShell({
    required this.backOffice,
    required this.locale,
    required this.brand,
    required this.dark,
    required this.reduceMotion,
    required this.language,
    required this.accent,
    required this.brightness,
    required this.motion,
  });
  final bool backOffice, dark, reduceMotion;
  final Locale locale;
  final PosBrand brand;
  final ValueChanged<Locale> language;
  final ValueChanged<PosBrand> accent;
  final ValueChanged<bool> brightness, motion;

  @override
  State<_GalleryShell> createState() => _GalleryShellState();
}

class _GalleryShellState extends State<_GalleryShell> {
  static const _routes = {
    GalleryRole.staff: [
      GalleryPage.sell,
      GalleryPage.tickets,
      GalleryPage.more,
    ],
    GalleryRole.kitchen: [
      GalleryPage.orders,
      GalleryPage.preparing,
      GalleryPage.ready,
      GalleryPage.more,
    ],
    GalleryRole.owner: [
      GalleryPage.home,
      GalleryPage.tickets,
      GalleryPage.reports,
      GalleryPage.alerts,
      GalleryPage.more,
    ],
    GalleryRole.backOffice: [
      GalleryPage.overview,
      GalleryPage.catalog,
      GalleryPage.operations,
      GalleryPage.management,
      GalleryPage.settings,
    ],
  };
  final _selected = <GalleryRole, int>{};
  final _pageKeys = <(GalleryRole, GalleryPage), GlobalKey>{};
  late GalleryRole _role = widget.backOffice
      ? GalleryRole.backOffice
      : GalleryRole.staff;
  GalleryState _state = GalleryState.content;
  GalleryRole? _ownerWorkspace;
  int _station = 0;
  final _kitchenStages = [
    GalleryPage.orders,
    GalleryPage.preparing,
    GalleryPage.ready,
  ];

  GalleryRole get _workspace => _ownerWorkspace ?? _role;
  String _label(GalleryPage page) => context.label(page.label);

  String _stateLabel(BuildContext context, GalleryState state) =>
      switch (state) {
        GalleryState.content => context.tr('ປົກກະຕິ', 'Content', 'เนื้อหา'),
        GalleryState.loading => context.tr('ກຳລັງໂຫຼດ', 'Loading', 'กำลังโหลด'),
        GalleryState.empty => context.tr('ຫວ່າງ', 'Empty', 'ว่าง'),
        GalleryState.error => context.tr('ຜິດພາດ', 'Error', 'ข้อผิดพลาด'),
        GalleryState.stale => context.tr('ອອບລາຍ', 'Offline', 'ออฟไลน์'),
        GalleryState.denied => context.tr(
          'ບໍ່ມີສິດ',
          'Permission denied',
          'ไม่มีสิทธิ์',
        ),
      };

  void _settings() => posBottomSheet<void>(
    context,
    context.tr('ຕັ້ງຄ່າການສະແດງ', 'Gallery settings', 'การตั้งค่าแกลเลอรี'),
    (context) => StatefulBuilder(
      builder: (context, update) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr('ພາສາ', 'Language', 'ภาษา'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Wrap(
            spacing: PosSpace.sm,
            children: [
              for (final (code, name) in [
                ('lo', 'ລາວ'),
                ('en', 'English'),
                ('th', 'ไทย'),
              ])
                ChoiceChip(
                  label: Text(name),
                  selected: widget.locale.languageCode == code,
                  onSelected: (_) {
                    widget.language(Locale(code));
                    update(() {});
                  },
                ),
            ],
          ),
          Text(
            context.tr('ສີຫຼັກ', 'Accent color', 'สีหลัก'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Wrap(
            spacing: PosSpace.sm,
            children: [
              for (final (brand, name) in [
                (PosBrand.forest, context.tr('ປ່າໄມ້', 'Forest', 'เขียวป่า')),
                (PosBrand.carbon, context.tr('ຖ່ານ', 'Carbon', 'ถ่าน')),
                (PosBrand.ocean, context.tr('ທະເລ', 'Ocean', 'ทะเล')),
                (
                  PosBrand.terracotta,
                  context.tr('ດິນເຜົາ', 'Terracotta', 'ดินเผา'),
                ),
                (PosBrand.plum, context.tr('ສີພລຳ', 'Plum', 'พลัม')),
              ])
                ChoiceChip(
                  label: Text(name),
                  selected: widget.brand == brand,
                  onSelected: (_) {
                    widget.accent(brand);
                    update(() {});
                  },
                ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.tr('ໂໝດມືດ', 'Dark mode', 'โหมดมืด')),
            value: widget.dark,
            onChanged: (value) {
              widget.brightness(value);
              update(() {});
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              context.tr(
                'ຫຼຸດການເຄື່ອນໄຫວ',
                'Reduce motion',
                'ลดการเคลื่อนไหว',
              ),
            ),
            value: widget.reduceMotion,
            onChanged: (value) {
              widget.motion(value);
              update(() {});
            },
          ),
          const Divider(),
          Text(
            context.tr('ສະຖານະຕົວຢ່າງ', 'Preview state', 'สถานะตัวอย่าง'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          Wrap(
            spacing: PosSpace.sm,
            children: [
              for (final state in GalleryState.values)
                ChoiceChip(
                  label: Text(_stateLabel(context, state)),
                  selected: _state == state,
                  onSelected: (_) {
                    setState(() => _state = state);
                    Navigator.pop(context);
                  },
                ),
            ],
          ),
          if (!widget.backOffice) ...[
            const Divider(),
            Text(
              context.tr('ບົດບາດຕົວຢ່າງ', 'Preview role', 'บทบาทตัวอย่าง'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Wrap(
              spacing: PosSpace.sm,
              children: [
                for (final role in [
                  GalleryRole.staff,
                  GalleryRole.kitchen,
                  GalleryRole.owner,
                ])
                  ChoiceChip(
                    label: Text(context.label(role.label)),
                    selected: _role == role,
                    onSelected: (_) => setState(() {
                      _role = role;
                      _ownerWorkspace = null;
                      _state = GalleryState.content;
                      update(() {});
                    }),
                  ),
              ],
            ),
          ],
        ],
      ),
    ),
  );

  void _select(int index) => setState(() {
    _selected[_workspace] = index;
    _state = GalleryState.content;
  });
  void _restore() => setState(() => _state = GalleryState.content);

  Widget _sample(GalleryRole role, GalleryPage page) => switch (page) {
    GalleryPage.sell => const SellExample(),
    GalleryPage.tickets => TicketExamples(owner: _role == GalleryRole.owner),
    GalleryPage.orders ||
    GalleryPage.preparing ||
    GalleryPage.ready => KitchenExample(
      page: page,
      station: _station,
      isActive: _kitchenStages[_station] == page,
      selectStation: (station) => setState(() => _station = station),
      advance: (station, next) =>
          setState(() => _kitchenStages[station] = next),
    ),
    GalleryPage.home ||
    GalleryPage.overview ||
    GalleryPage.reports => DashboardExample(page: page),
    GalleryPage.catalog => const CatalogExample(),
    GalleryPage.alerts || GalleryPage.operations => OperationsExample(
      owner: role != GalleryRole.kitchen,
    ),
    GalleryPage.management => ScenarioList(items: managementExamples),
    GalleryPage.settings || GalleryPage.more => ListView(
      children: [
        Wrap(
          spacing: PosSpace.sm,
          runSpacing: PosSpace.sm,
          children: [
            PosButton(
              context.tr(
                'ພາສາ ແລະ ຮູບແບບ',
                'Language and appearance',
                'ภาษาและรูปแบบ',
              ),
              icon: LucideIcons.settings,
              onPressed: _settings,
            ),
            if (_role == GalleryRole.owner)
              for (final (workspace, label) in [
                (
                  GalleryRole.staff,
                  context.tr('ໜ້າຂາຍ', 'Sales workspace', 'พื้นที่งานขาย'),
                ),
                (
                  GalleryRole.kitchen,
                  context.tr('ໜ້າຄົວ', 'Kitchen workspace', 'พื้นที่งานครัว'),
                ),
              ])
                PosButton(
                  label,
                  kind: PosButtonKind.secondary,
                  onPressed: () => setState(() => _ownerWorkspace = workspace),
                ),
          ],
        ),
        const SizedBox(height: PosSpace.lg),
        if (role == GalleryRole.kitchen)
          const ScenarioMenu(items: kitchenExamples)
        else ...[
          const ComponentExamples(),
          const SizedBox(height: PosSpace.lg),
          ScenarioMenu(
            items: role == GalleryRole.backOffice
                ? backOfficeExamples
                : role == GalleryRole.owner
                ? ownerExamples
                : staffExamples,
          ),
        ],
      ],
    ),
  };

  @override
  Widget build(BuildContext context) {
    final routes = _routes[_workspace]!;
    final index = _selected[_workspace] ?? 0;
    final page = routes[index];
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, bounds) {
        final sidebar =
            bounds.maxWidth >= PosLayout.desktop && widget.backOffice;
        final rail = !sidebar && bounds.maxWidth >= PosLayout.expanded;
        // Keep visited role and destination subtrees mounted so a preview draft survives navigation.
        _pageKeys.putIfAbsent((_workspace, page), GlobalKey.new);
        final nav = PosNavigation(
          routes: routes,
          selected: index,
          onSelected: _select,
          vertical: sidebar || rail,
          wide: sidebar,
        );
        return Scaffold(
          bottomNavigationBar: sidebar || rail ? null : nav,
          body: SafeArea(
            child: Row(
              children: [
                if (sidebar || rail) nav,
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Material(
                        color: colors.surface,
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: bounds.maxWidth >= PosLayout.compact
                                ? PosSpace.xl
                                : PosSpace.lg,
                            vertical: PosSpace.sm,
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  color: colors.primary,
                                  borderRadius: const BorderRadius.all(
                                    PosLayout.r8,
                                  ),
                                ),
                                child: Icon(
                                  LucideIcons.leaf,
                                  size: 21,
                                  color: colors.onPrimary,
                                ),
                              ),
                              const SizedBox(width: PosSpace.md),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Kanghan Valley',
                                      style: text.titleMedium,
                                    ),
                                    Text(
                                      context.tr(
                                        'ແກລເລີຣີຕົວຢ່າງ',
                                        'Design gallery',
                                        'แกลเลอรีตัวอย่าง',
                                      ),
                                      style: text.bodySmall?.copyWith(
                                        color: colors.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (bounds.maxWidth >= PosLayout.compact)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    right: PosSpace.sm,
                                  ),
                                  child: Text(
                                    context.label(_role.label),
                                    style: text.labelLarge,
                                  ),
                                ),
                              PosIconButton(
                                LucideIcons.slidersHorizontal,
                                context.tr(
                                  'ຕັ້ງຄ່າການສະແດງ',
                                  'Gallery settings',
                                  'การตั้งค่าแกลเลอรี',
                                ),
                                onPressed: _settings,
                              ),
                            ],
                          ),
                        ),
                      ),
                      Divider(height: 1, color: colors.outlineVariant),
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          bounds.maxWidth >= PosLayout.compact
                              ? PosSpace.xl
                              : PosSpace.lg,
                          PosSpace.lg,
                          PosSpace.lg,
                          PosSpace.md,
                        ),
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: PosSpace.sm,
                          runSpacing: PosSpace.xs,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  context.tr(
                                    'ວຽງຈັນ · ຂໍ້ມູນຕົວຢ່າງ',
                                    'Vientiane · Sample data',
                                    'เวียงจันทน์ · ข้อมูลตัวอย่าง',
                                  ),
                                  style: text.labelSmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                                Semantics(
                                  header: true,
                                  child: Text(
                                    _label(page),
                                    style: text.headlineSmall,
                                  ),
                                ),
                              ],
                            ),
                            if (_ownerWorkspace != null)
                              PosButton(
                                context.tr(
                                  'ກັບໜ້າເຈົ້າຂອງ',
                                  'Return to owner',
                                  'กลับหน้าเจ้าของ',
                                ),
                                kind: PosButtonKind.tertiary,
                                onPressed: () =>
                                    setState(() => _ownerWorkspace = null),
                              ),
                          ],
                        ),
                      ),
                      if (_state == GalleryState.stale)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: PosSpace.lg,
                            vertical: PosSpace.sm,
                          ),
                          child: PosSyncIndicator(
                            PosSync.stale,
                            lastUpdated: context.tr(
                              'ອັບເດດລ່າສຸດ 14:32',
                              'Last updated 14:32',
                              'อัปเดตล่าสุด 14:32',
                            ),
                          ),
                        ),
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            bounds.maxWidth >= PosLayout.compact
                                ? PosSpace.xl
                                : PosSpace.lg,
                            0,
                            bounds.maxWidth >= PosLayout.compact
                                ? PosSpace.xl
                                : PosSpace.lg,
                            PosSpace.sm,
                          ),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              for (final entry in _pageKeys.entries)
                                Offstage(
                                  key: ValueKey(entry.key),
                                  offstage:
                                      entry.key != (_workspace, page) ||
                                      (_state != GalleryState.content &&
                                          _state != GalleryState.stale),
                                  child: TickerMode(
                                    enabled: entry.key == (_workspace, page),
                                    child: FocusScope(
                                      canRequestFocus:
                                          entry.key == (_workspace, page) &&
                                          (_state == GalleryState.content ||
                                              _state == GalleryState.stale),
                                      descendantsAreFocusable:
                                          entry.key == (_workspace, page) &&
                                          (_state == GalleryState.content ||
                                              _state == GalleryState.stale),
                                      child: KeyedSubtree(
                                        key: entry.value,
                                        child: _sample(
                                          entry.key.$1,
                                          entry.key.$2,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              if (_state != GalleryState.content &&
                                  _state != GalleryState.stale)
                                ListView(
                                  children: [
                                    switch (_state) {
                                      GalleryState.loading => PosPanel(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            Text(_stateLabel(context, _state)),
                                            const SizedBox(height: PosSpace.md),
                                            LinearProgressIndicator(
                                              value:
                                                  MediaQuery.disableAnimationsOf(
                                                    context,
                                                  )
                                                  ? .35
                                                  : null,
                                            ),
                                            const SizedBox(height: PosSpace.lg),
                                            for (
                                              var index = 0;
                                              index < 3;
                                              index++
                                            )
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                  bottom: PosSpace.sm,
                                                ),
                                                child: Container(
                                                  height: 48,
                                                  decoration: BoxDecoration(
                                                    color:
                                                        colors.primaryContainer,
                                                    borderRadius:
                                                        const BorderRadius.all(
                                                          PosLayout.r8,
                                                        ),
                                                  ),
                                                ),
                                              ),
                                            PosButton(
                                              context.tr(
                                                'ສະແດງຕົວຢ່າງ',
                                                'Show content',
                                                'แสดงเนื้อหา',
                                              ),
                                              onPressed: _restore,
                                            ),
                                          ],
                                        ),
                                      ),
                                      GalleryState.empty => PosEmptyState(
                                        context.tr(
                                          'ຍັງບໍ່ມີລາຍການ',
                                          'Nothing here yet',
                                          'ยังไม่มีรายการ',
                                        ),
                                        context.tr(
                                          'ເບິ່ງລາຍການຕົວຢ່າງ',
                                          'View the sample records',
                                          'ดูรายการตัวอย่าง',
                                        ),
                                        action: PosButton(
                                          context.tr(
                                            'ສະແດງຕົວຢ່າງ',
                                            'Show content',
                                            'แสดงเนื้อหา',
                                          ),
                                          onPressed: _restore,
                                        ),
                                      ),
                                      GalleryState.error => PosErrorState(
                                        reference: 'DEMO-402',
                                        retry: _restore,
                                      ),
                                      _ => PosEmptyState(
                                        _stateLabel(context, _state),
                                        context.tr(
                                          'ຕິດຕໍ່ເຈົ້າຂອງເພື່ອຂໍສິດ',
                                          'Contact an owner for access',
                                          'ติดต่อเจ้าของเพื่อขอสิทธิ์',
                                        ),
                                        icon: LucideIcons.lock,
                                        action: PosButton(
                                          context.tr(
                                            'ກັບຫາຕົວຢ່າງ',
                                            'Return to preview',
                                            'กลับสู่ตัวอย่าง',
                                          ),
                                          onPressed: _restore,
                                        ),
                                      ),
                                    },
                                  ],
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class PosNavigation extends StatelessWidget {
  const PosNavigation({
    super.key,
    required this.routes,
    required this.selected,
    required this.onSelected,
    required this.vertical,
    required this.wide,
  });
  final List<GalleryPage> routes;
  final int selected;
  final ValueChanged<int> onSelected;
  final bool vertical, wide;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget destination(int index) {
      final page = routes[index];
      final active = selected == index;
      final label = context.label(page.label);
      final foreground = active
          ? colors.onPrimaryContainer
          : colors.onSurfaceVariant;
      final icon = Icon(page.icon, size: 22, color: foreground);
      final text = Text(
        label,
        textAlign: wide ? TextAlign.start : TextAlign.center,
        style: Theme.of(context).textTheme.labelSmall!
            .copyWith(color: foreground),
      );
      return Semantics(
        selected: active,
        button: true,
        child: Material(
          color: active ? colors.primaryContainer : Colors.transparent,
          borderRadius: const BorderRadius.all(PosLayout.r8),
          child: InkWell(
            onTap: () => onSelected(index),
            borderRadius: const BorderRadius.all(PosLayout.r8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: wide ? PosSpace.lg : PosSpace.xs,
                  vertical: PosSpace.sm,
                ),
                child: wide
                    ? Row(
                        children: [
                          icon,
                          const SizedBox(width: PosSpace.md),
                          Expanded(child: text),
                        ],
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          icon,
                          const SizedBox(height: PosSpace.xs),
                          text,
                        ],
                      ),
              ),
            ),
          ),
        ),
      );
    }

    return Material(
      color: colors.surface,
      child: vertical
          ? Container(
              width: wide ? 218 : 96,
              decoration: BoxDecoration(
                border: Border(right: BorderSide(color: colors.outlineVariant)),
              ),
              padding: EdgeInsets.all(wide ? PosSpace.lg : PosSpace.sm),
              child: ListView(
                children: [
                  if (wide) ...[
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: PosSpace.lg,
                        vertical: PosSpace.md,
                      ),
                      child: Text(
                        context.tr('ຫ້ອງການ', 'Back Office', 'สำนักงาน'),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    const SizedBox(height: PosSpace.lg),
                  ],
                  for (var index = 0; index < routes.length; index++) ...[
                    destination(index),
                    const SizedBox(height: PosSpace.xs),
                  ],
                ],
              ),
            )
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: PosSpace.sm,
                  vertical: PosSpace.xs,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var index = 0; index < routes.length; index++)
                      Expanded(child: destination(index)),
                  ],
                ),
              ),
            ),
    );
  }
}
