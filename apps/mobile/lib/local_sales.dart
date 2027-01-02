import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_local_store/pos_local_store.dart';
import 'package:pos_localization/pos_localization.dart';

import 'local_performance.dart';
import 'local_search_benchmark.dart';

typedef SalesSessionOpener = Future<LocalSalesSession> Function(GalleryRole);
typedef QaBenchmarkRead = Future<List<CachedProduct>> Function(
  SyntheticLocalStore store,
  String query,
);
typedef DraftTarget = ({String? ticketId, String? newName});

const _fixtureCount = int.fromEnvironment(
  'POS_FIXTURE_COUNT',
  defaultValue: 157,
);
const _fixtureOption = '00000000-0000-4000-8000-000000000004';

class LocalSalesSession {
  LocalSalesSession._(
    this.store,
    this.draftId,
    this.products,
    this.lines,
    this.target,
    this.reusedCache,
  );
  final SyntheticLocalStore store;
  final String draftId;
  final List<CachedProduct> products;
  final List<DraftLineSnapshot> lines;
  final DraftTarget target;
  final bool reusedCache;
  Future<void>? _closing;

  static Future<LocalSalesSession> open(
    SyntheticLocalStore store,
    String draftId,
    int fixtureCount, {
    bool preserveExistingFixture = false,
  }) async {
    try {
      final existing = preserveExistingFixture ? await store.catalogCount() : 0;
      final count = existing == 157 || existing == 5000
          ? existing
          : fixtureCount;
      final reusedCache = await store.ensureCatalog(count);
      await store.resumeOrCreateDraft(draftId);
      return LocalSalesSession._(
        store,
        draftId,
        await store.search(''),
        await store.draftLines(draftId),
        await store.draftTarget(draftId),
        reusedCache,
      );
    } catch (_) {
      await store.close();
      rethrow;
    }
  }

  Future<void> close() => _closing ??= store.close();
}

/// Separate synthetic profile per gallery identity; not a logged-in user.
Future<LocalSalesSession> openFixtureSession(GalleryRole identity) async {
  if (identity != GalleryRole.staff && identity != GalleryRole.owner) {
    throw StateError('Sales workspace is not available for this fixture role');
  }
  final dir = await getApplicationSupportDirectory();
  final profile = identity == GalleryRole.staff
      ? '000000000001'
      : '000000000002';
  final scope = LocalScope(
    '10000001-0000-4000-8000-000000000001',
    '10000001-0000-4000-8000-000000000002',
    '10000002-0000-4000-8000-$profile',
  );
  return LocalSalesSession.open(
    SyntheticLocalStore.open(
      File('${dir.path}/pos-fnd03-${identity.name}.sqlite'),
      scope,
    ),
    '10000003-0000-4000-8000-$profile',
    _fixtureCount,
    preserveExistingFixture:
        const bool.fromEnvironment('POS_FND03_BENCHMARK') ||
        const bool.fromEnvironment('POS_FND03_AUTOMATED'),
  );
}

String _uuid() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((n) => n.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

String? _fixtureTicketId(String label) => switch (label) {
  '#0125' => '10000004-0000-4000-8000-000000000125',
  '#0126' => '10000004-0000-4000-8000-000000000126',
  '#0127' => '10000004-0000-4000-8000-000000000127',
  _ => null,
};

String? _targetLabel(DraftTarget? target) {
  if (target == null) return null;
  return switch (target.ticketId) {
    '10000004-0000-4000-8000-000000000125' => '#0125',
    '10000004-0000-4000-8000-000000000126' => '#0126',
    '10000004-0000-4000-8000-000000000127' => '#0127',
    final id? => id,
    null => target.newName,
  };
}

/// Real on-device cached Sales prototype in the existing role shell. It
/// retains synthetic local edits, never sends an order or accepts money.
class LocalSalesWorkspace extends StatefulWidget {
  const LocalSalesWorkspace({
    super.key,
    required this.identity,
    required this.openSession,
    this.request,
    this.qaRoutes,
    this.qaBenchmarkRead,
  });
  final GalleryRole identity;
  final SalesSessionOpener openSession;
  final TicketDraftRequest? request;
  final RouteObserver<ModalRoute<dynamic>>? qaRoutes;
  final QaBenchmarkRead? qaBenchmarkRead;
  @override
  State<LocalSalesWorkspace> createState() => _LocalSalesWorkspaceState();
}

class _LocalSalesWorkspaceState extends State<LocalSalesWorkspace>
    with WidgetsBindingObserver, RouteAware {
  final _search = TextEditingController();
  final _qaSearch = TextEditingController();
  final _catalogStorage = PageStorageBucket();
  late final _probe = LocalPerformanceProbe(
    enabled:
        widget.qaRoutes != null ||
        const bool.fromEnvironment('POS_FND03_BENCHMARK'),
  );
  LocalSalesSession? _session;
  List<CachedProduct> _products = [];
  List<DraftLineSnapshot> _lines = [];
  DraftTarget? _target;
  bool _loading = true;
  bool _failed = false;
  bool _writeFailed = false;
  bool _searchFailed = false;
  bool _list = false;
  MenuGroup? _group;
  int _pending = 0;
  int _queryVersion = 0;
  int _fixtureSize = 0;
  ModalRoute<dynamic>? _route;
  ValueListenable<TickerModeData>? _tickerEnabled;
  SearchBenchmarkRun? _benchmark;
  List<CachedProduct>? _benchmarkProducts;
  bool get _benchmarkRunning => _benchmark != null;
  bool get _benchmarkVisible =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      (_route?.isCurrent ?? false) &&
      (_tickerEnabled?.value.enabled ?? false);
  FixtureSearchReport? _benchmarkReport;
  Future<void> _tail = Future.value();

  @override
  void initState() {
    super.initState();
    if (widget.qaRoutes != null) {
      WidgetsBinding.instance.addObserver(this);
    }
    unawaited(_open());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.qaRoutes == null) return;
    final route = ModalRoute.of(context);
    if (route != _route) {
      _benchmark?.cancel();
      widget.qaRoutes?.unsubscribe(this);
      _route = route;
      if (route != null) widget.qaRoutes?.subscribe(this, route);
    }
    final ticker = TickerMode.getValuesNotifier(context);
    if (ticker != _tickerEnabled) {
      _tickerEnabled?.removeListener(_onTickerModeChanged);
      _tickerEnabled = ticker..addListener(_onTickerModeChanged);
    }
    _onTickerModeChanged();
  }

  void _onTickerModeChanged() {
    if (!_benchmarkVisible) _benchmark?.cancel();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _benchmark?.cancel();
  }

  @override
  void didPushNext() => _benchmark?.cancel();

  @override
  void didPop() => _benchmark?.cancel();

  @override
  void didUpdateWidget(covariant LocalSalesWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_session != null &&
        widget.request != null &&
        widget.request != oldWidget.request) {
      unawaited(_selectTicket(widget.request!.ticket));
    }
  }

  Future<void> _open() async {
    final timer = Stopwatch()..start();
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final session = await widget.openSession(widget.identity);
      if (!mounted) {
        await session.close();
        return;
      }
      setState(() {
        _session = session;
        _products = session.products;
        _fixtureSize = session.products.length;
        _lines = session.lines;
        _target = session.target;
        _loading = false;
      });
      if (session.reusedCache) {
        _afterFrame(LocalMetric.warmCachedOpen, timer);
      }
      if (widget.request case final request?) {
        await _selectTicket(request.ticket);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  Future<void> _query(String query) async {
    final session = _session;
    if (session == null || _benchmarkRunning) return;
    final version = ++_queryVersion;
    final timer = Stopwatch()..start();
    try {
      final data = await session.store.search(query);
      if (!mounted || version != _queryVersion) return;
      setState(() {
        _products = data;
        _searchFailed = false;
      });
      _afterFrame(
        LocalMetric.searchToFrame,
        timer,
        current: () => version == _queryVersion && !_benchmarkRunning,
      );
    } catch (_) {
      if (mounted && version == _queryVersion) {
        setState(() => _searchFailed = true);
      }
    }
  }

  bool _canSample(SearchBenchmarkRun run) =>
      mounted &&
      identical(_benchmark, run) &&
      !run.isCancelled &&
      _benchmarkVisible;

  Future<bool> _sampleSearch(
    SearchBenchmarkRun run,
    LocalSalesSession session,
    SearchCase testCase,
    LocalPerformanceProbe samples,
  ) async {
    if (!_canSample(run)) return false;
    final timer = Stopwatch()..start();
    final query = testCase.query;
    final products = await run.waitFor(
      widget.qaBenchmarkRead?.call(session.store, query) ??
          session.store.search(query),
    );
    if (!_canSample(run) || products?.length != testCase.expectedCount) {
      return false;
    }
    final frame = Completer<Duration>();
    _qaSearch.text = query;
    setState(() {
      _benchmarkProducts = products;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      frame.complete(timer.elapsed);
    });
    final elapsed = await run.waitFor(frame.future);
    if (elapsed == null || !_canSample(run)) return false;
    samples.record(LocalMetric.searchToFrame, elapsed);
    return true;
  }

  Future<void> _runSearchBenchmark() async {
    final session = _session;
    if (!mounted ||
        widget.qaRoutes == null ||
        !_benchmarkVisible ||
        session == null ||
        _benchmarkRunning ||
        _loading ||
        _pending != 0 ||
        (_fixtureSize != 157 && _fixtureSize != 5000)) {
      return;
    }
    final size = _fixtureSize;
    final inputs = fixtureSearchCases(size);
    final samples = LocalPerformanceProbe(enabled: true);
    final run = SearchBenchmarkRun();
    FocusScope.of(context).unfocus();
    _qaSearch.clear();
    setState(() {
      _benchmark = run;
      _benchmarkReport = null;
    });
    try {
      await run.waitFor(
        Future.delayed(const Duration(milliseconds: 400), () => true),
      );
      await runFixtureSearchCases(
        inputs,
        (testCase) => _sampleSearch(run, session, testCase, samples),
      );
    } on Exception {
      // A failed query ends the run and preserves the already measured prefix.
      run.cancel();
    } finally {
      if (mounted) {
        setState(() {
          // The user's search, filter and results were never replaced.
          _benchmark = null;
          _benchmarkProducts = null;
          _benchmarkReport = FixtureSearchReport(
            fixtureCount: size,
            expectedSamples: inputs.length,
            completed: samples.summary(LocalMetric.searchToFrame)?.count ?? 0,
            probe: samples,
          );
        });
      }
    }
  }

  void _afterFrame(
    LocalMetric metric,
    Stopwatch timer, {
    bool Function()? current,
  }) {
    if (!_probe.enabled) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !TickerMode.valuesOf(context).enabled ||
          !(current?.call() ?? true)) {
        return;
      }
      _probe.record(metric, timer.elapsed);
    });
  }

  Future<void> _changeFixture(int count) {
    final session = _session;
    if (!_probe.enabled ||
        session == null ||
        _pending != 0 ||
        _benchmarkRunning ||
        _loading ||
        count == _fixtureSize) {
      return Future.value();
    }
    ++_queryVersion;
    setState(() {
      _loading = true;
      _writeFailed = false;
      _searchFailed = false;
    });
    final job = _tail.then((_) async {
      try {
        await session.store.ensureCatalog(count);
        final products = await session.store.search('');
        final lines = await session.store.draftLines(session.draftId);
        final target = await session.store.draftTarget(session.draftId);
        if (!mounted) return;
        _search.clear();
        _probe.reset();
        setState(() {
          _products = products;
          _lines = lines;
          _target = target;
          _fixtureSize = products.length;
          _group = null;
          _benchmarkReport = null;
        });
      } catch (_) {
        if (mounted) setState(() => _writeFailed = true);
      } finally {
        if (mounted) setState(() => _loading = false);
      }
    });
    _tail = job;
    return job;
  }

  Future<void> _showMetrics() =>
      posBottomSheet<bool>(
        context,
        'FND-03 QA timings (synthetic)',
        (sheet) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${kReleaseMode
                  ? 'Release'
                  : kProfileMode
                  ? 'Profile'
                  : 'Debug'} '
              '· ${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
            ),
            const Text(
              'Build: ${String.fromEnvironment('POS_BUILD_SHA', defaultValue: 'unrecorded')}',
            ),
            Text('Fixture products: $_fixtureSize'),
            if (widget.qaRoutes != null)
              const Text('Programmatic query to Flutter framework frame.'),
            const Text(
              'Switch fixture size; existing synthetic drafts are retained.',
            ),
            for (final count in [157, 5000])
              PosButton(
                '$count products',
                kind: PosButtonKind.secondary,
                onPressed: _fixtureSize == count || _pending != 0
                    ? null
                    : () {
                        Navigator.of(sheet).pop();
                        unawaited(_changeFixture(count));
                      },
              ),
            if (widget.qaRoutes != null) ...[
              PosButton(
                'Run 120 automated searches',
                kind: PosButtonKind.secondary,
                onPressed: _pending != 0 || _benchmarkRunning
                    ? null
                    : () {
                        Navigator.of(sheet).pop(true);
                      },
              ),
              if (_benchmarkReport case final report?) ...[
                Text(
                  'Automated searches: ${report.completed}/${report.expectedSamples} '
                  '${report.complete ? 'complete' : 'INCOMPLETE'}',
                ),
                if (report.probe.summary(LocalMetric.searchToFrame)
                    case final stats?)
                  Text(
                    'p50 ${stats.p50.toStringAsFixed(1)} ms · '
                    'p95 ${stats.p95.toStringAsFixed(1)} ms · '
                    'p99 ${stats.p99.toStringAsFixed(1)} ms',
                  ),
                PosButton(
                  'Copy automated report (raw samples)',
                  kind: PosButtonKind.secondary,
                  onPressed: () {
                    unawaited(
                      Clipboard.setData(
                        ClipboardData(
                          text: report.export(
                            build: const String.fromEnvironment(
                              'POS_BUILD_SHA',
                              defaultValue: 'unrecorded',
                            ),
                            os: '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
                            mode: kReleaseMode
                                ? 'release'
                                : kProfileMode
                                ? 'profile'
                                : 'debug',
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ],
            const Text(
              'Framework post-frame timings, not physical display latency. '
              'Cached open excludes first-time seed. Use release/profile results.',
            ),
            for (final metric in LocalMetric.values)
              if (_probe.summary(metric) case final stats?)
                Text(
                  '${metric.name}: n=${stats.count}, '
                  'p50 ${stats.p50.toStringAsFixed(1)} ms, '
                  'p95 ${stats.p95.toStringAsFixed(1)} ms, '
                  'p99 ${stats.p99.toStringAsFixed(1)} ms',
                )
              else
                Text('${metric.name}: no samples'),
            PosButton(
              'Reset samples',
              kind: PosButtonKind.secondary,
              onPressed: () {
                _probe.reset();
                Navigator.of(sheet).pop();
              },
            ),
          ],
        ),
      ).then((shouldRun) async {
        if (shouldRun == true && mounted) await _runSearchBenchmark();
      });

  Future<void> _enqueue(Future<void> Function(LocalSalesSession) operation) {
    final session = _session;
    if (session == null) return Future.value();
    setState(() {
      _pending++;
      _writeFailed = false;
    });
    final job = _tail.then((_) async {
      try {
        await operation(session);
        final lines = await session.store.draftLines(session.draftId);
        final target = await session.store.draftTarget(session.draftId);
        if (mounted) {
          setState(() {
            _lines = lines;
            _target = target;
          });
        }
      } catch (_) {
        if (mounted) setState(() => _writeFailed = true);
      } finally {
        if (mounted) setState(() => _pending--);
      }
    });
    _tail = job;
    return job;
  }

  Future<void> _selectTicket(String label) => _enqueue((session) async {
    final id = _fixtureTicketId(label);
    await session.store.setDraftTarget(
      session.draftId,
      ticketId: id,
      newName: id == null ? label : null,
    );
  });

  Future<void> _chooseTicket() async {
    final picked = await posBottomSheet<String>(
      context,
      context.tr('ເລືອກບິນອໍເດີ', 'Choose a ticket', 'เลือกบิลออเดอร์'),
      (_) => const PosTicketPicker(),
    );
    if (mounted && picked != null) await _selectTicket(picked);
  }

  bool _isCoffee(CachedProduct p) => p.nameEn.startsWith('Coffee');
  bool _hasFixtureModifier(CachedProduct p) =>
      (int.tryParse(p.sku.split('-').last) ?? 1) % 10 == 0;

  MenuSample _card(CachedProduct p) => MenuSample(
    p.id,
    (lo: p.nameLo, en: p.nameEn, th: p.nameTh),
    p.priceLak,
    _isCoffee(p) ? MenuGroup.drinks : MenuGroup.food,
    soldOut: !p.available,
    modifiers: _hasFixtureModifier(p),
    photoId: _isCoffee(p) ? 'CF01' : 'FD01',
  );

  Future<void> _add(CachedProduct p) async {
    if (!p.available) return;
    final timer = Stopwatch()..start();
    String? optionId;
    if (_hasFixtureModifier(p)) {
      final choice = posBottomSheet<String>(
        context,
        context.tr('ເລືອກຕົວເລືອກ', 'Choose an option', 'เลือกตัวเลือก'),
        (sheet) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PosButton(
              sheet.tr('ປົກກະຕິ', 'Standard', 'ปกติ'),
              onPressed: () => Navigator.pop(sheet, 'standard'),
            ),
            PosButton(
              sheet.tr(
                'ເພີ່ມນົມ +${sheet.lak(5000)}',
                'Extra milk +${sheet.lak(5000)}',
                'เพิ่มนม +${sheet.lak(5000)}',
              ),
              kind: PosButtonKind.secondary,
              onPressed: () => Navigator.pop(sheet, _fixtureOption),
            ),
          ],
        ),
      );
      _afterFrame(LocalMetric.tapFeedback, timer);
      final chosen = await choice;
      if (chosen == null || !mounted) return;
      optionId = chosen == 'standard' ? null : chosen;
    }
    final pending = _enqueue(
      (session) => session.store.addLine(
        draftId: session.draftId,
        lineId: _uuid(),
        productId: p.id,
        quantity: 1,
        optionId: optionId,
      ),
    );
    if (!_hasFixtureModifier(p)) {
      _afterFrame(LocalMetric.tapFeedback, timer);
    }
    await pending;
  }

  Widget _cart(BuildContext context, {required VoidCallback refresh}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_targetLabel(_target) case final target?)
        Text(
          context.tr(
            'ຮ່າງບິນ $target',
            'Draft for $target',
            'ฉบับร่างสำหรับ $target',
          ),
        ),
      if (_lines.isEmpty)
        Text(context.tr('ກະຕ່າຫວ່າງ', 'Cart is empty', 'ตะกร้าว่าง')),
      for (final line in _lines) ...[
        Text(line.productName),
        Text(context.lak(line.totalLak)),
        if (line.unitModifierLak > 0)
          Text(context.tr('ເພີ່ມພິເສດ', 'Extra', 'เพิ่มพิเศษ')),
        PosQuantityStepper(
          value: line.quantity,
          min: _pending == 0 ? 0 : line.quantity,
          max: _pending == 0 ? 99 : line.quantity,
          onChanged: (quantity) async {
            if (_pending != 0) return;
            final job = _enqueue(
              (session) =>
                  session.store.setQuantity(session.draftId, line.id, quantity),
            );
            refresh();
            await job;
            refresh();
          },
        ),
        const Divider(),
      ],
      if (_writeFailed)
        Text(
          context.tr(
            'ບັນທຶກບໍ່ສຳເລັດ',
            'Not saved. Please retry.',
            'บันทึกไม่สำเร็จ กรุณาลองใหม่',
          ),
        ),
      PosButton(
        context.tr(
          'ເລືອກບິນສຳລັບຮ່າງ',
          'Choose ticket for draft',
          'เลือกบิลสำหรับฉบับร่าง',
        ),
        height: PosLayout.send,
        onPressed: _lines.isEmpty || _pending != 0
            ? null
            : () async {
                await _chooseTicket();
                refresh();
              },
      ),
    ],
  );

  Future<void> _showCart() => posBottomSheet<void>(
    context,
    context.tr('ກະຕ່າ', 'Cart', 'ตะกร้า'),
    (_) => StatefulBuilder(
      builder: (sheet, update) => _cart(
        sheet,
        refresh: () {
          if (sheet.mounted) update(() {});
        },
      ),
    ),
  );

  @override
  void dispose() {
    _benchmark?.cancel();
    _tickerEnabled?.removeListener(_onTickerModeChanged);
    widget.qaRoutes?.unsubscribe(this);
    if (widget.qaRoutes != null) {
      WidgetsBinding.instance.removeObserver(this);
    }
    _search.dispose();
    _qaSearch.dispose();
    final session = _session;
    if (session != null) unawaited(_tail.then((_) => session.close()));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_failed) {
      return PosEmptyState(
        context.tr(
          'ເປີດຂໍ້ມູນບໍ່ສຳເລັດ',
          'Local store unavailable',
          'เปิดข้อมูลไม่สำเร็จ',
        ),
        context.tr(
          'ລອງໃໝ່. ບໍ່ມີການລຶບຮ່າງ.',
          'Retry. Drafts were not reset.',
          'ลองใหม่ ไม่ได้ลบฉบับร่าง',
        ),
        action: PosButton(
          context.tr('ລອງໃໝ່', 'Retry', 'ลองใหม่'),
          onPressed: _open,
        ),
      );
    }
    final visible =
        _benchmarkProducts ??
        _products
            .where(
              (p) =>
                  _group == null ||
                  (_isCoffee(p) ? MenuGroup.drinks : MenuGroup.food) == _group,
            )
            .toList();
    final count = _lines.fold<int>(0, (n, line) => n + line.quantity);
    final total = _lines.fold<int>(0, (n, line) => n + line.totalLak);
    return LayoutBuilder(
      builder: (context, bounds) {
        final list =
            _list || bounds.maxWidth < 335 || PosCompact.largeText(context);
        final columns = bounds.maxWidth >= 650 ? 5 : 3;
        final operatorCatalog = widget.qaRoutes != null && !_benchmarkRunning;
        final catalog = visible.isEmpty
            ? PosEmptyState(
                context.tr('ບໍ່ພົບເມນູ', 'No products found', 'ไม่พบสินค้า'),
                context.tr(
                  'ລອງຄຳຄົ້ນອື່ນ',
                  'Try a different search',
                  'ลองคำค้นอื่น',
                ),
              )
            : list
            ? ListView.builder(
                key: operatorCatalog
                    ? const PageStorageKey('sales-list')
                    : null,
                primary: false,
                itemCount: visible.length,
                itemBuilder: (context, i) => Padding(
                  padding: const EdgeInsets.only(bottom: PosCompact.gap),
                  child: PosProductCard(
                    _card(visible[i]),
                    compact: true,
                    onAdd: () => _add(visible[i]),
                  ),
                ),
              )
            : GridView.builder(
                key: operatorCatalog
                    ? const PageStorageKey('sales-grid')
                    : null,
                primary: false,
                itemCount: visible.length,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisExtent: PosCompact.cardHeight,
                  mainAxisSpacing: PosCompact.gap,
                  crossAxisSpacing: PosCompact.gap,
                ),
                itemBuilder: (context, i) => PosProductCard(
                  _card(visible[i]),
                  key: ValueKey(visible[i].id),
                  fixedGrid: true,
                  onAdd: () => _add(visible[i]),
                ),
              );
        final listBody = operatorCatalog
            ? PageStorage(bucket: _catalogStorage, child: catalog)
            : _suspendInput(catalog);
        final header = <Widget>[
          if (_targetLabel(_target) case final target?)
            Text(
              context.tr(
                'ຮ່າງບິນ $target',
                'Draft for $target',
                'ฉบับร่างสำหรับ $target',
              ),
            ),
          Row(
            children: [
              Expanded(
                child: _suspendInput(
                  PosSearchBar(
                    controller: _benchmarkRunning ? _qaSearch : _search,
                    label: context.tr('ຄົ້ນຫາເມນູ', 'Search menu', 'ค้นหาเมนู'),
                    onChanged: _query,
                  ),
                ),
              ),
              PosIconButton(
                _list ? LucideIcons.layoutGrid : LucideIcons.list,
                context.tr('ປ່ຽນມຸມມອງ', 'Change view', 'เปลี่ยนมุมมอง'),
                onPressed: _benchmarkRunning
                    ? null
                    : () => setState(() => _list = !_list),
              ),
              _suspendInput(const MenuCreditsButton()),
              if (_probe.enabled)
                PosIconButton(
                  _benchmarkRunning ? LucideIcons.square : LucideIcons.timer,
                  _benchmarkRunning
                      ? 'Stop automated searches'
                      : 'FND-03 QA timings',
                  onPressed: _benchmarkRunning
                      ? _benchmark!.cancel
                      : _showMetrics,
                ),
            ],
          ),
          Wrap(
            spacing: PosSpace.sm,
            children: [
              for (final group in [null, ...MenuGroup.values])
                ChoiceChip(
                  label: Text(
                    group == null
                        ? context.tr('ທັງໝົດ', 'All', 'ทั้งหมด')
                        : context.label(group.label),
                  ),
                  selected: _group == group,
                  onSelected: _benchmarkRunning
                      ? null
                      : (_) => setState(() => _group = group),
                ),
            ],
          ),
          if (_searchFailed)
            Text(
              context.tr(
                'ຄົ້ນຫາບໍ່ສຳເລັດ',
                'Search failed; showing last results',
                'ค้นหาไม่สำเร็จ แสดงผลล่าสุด',
              ),
            ),
          if (_pending > 0)
            Text(context.tr('ກຳລັງບັນທຶກ', 'Saving draft…', 'กำลังบันทึก')),
          if (_writeFailed)
            Text(
              context.tr(
                'ບັນທຶກບໍ່ສຳເລັດ',
                'Not saved. Please retry.',
                'บันทึกไม่สำเร็จ กรุณาลองใหม่',
              ),
            ),
          const SizedBox(height: PosCompact.gap),
        ];
        final cartBar = PosCartBar(
          count: count,
          total: total,
          onPressed: count == 0 || _benchmarkRunning ? null : _showCart,
        );
        if (bounds.maxHeight < 400 ||
            MediaQuery.textScalerOf(context).scale(16) > 24) {
          return ListView(
            children: [
              cartBar,
              ...header,
              SizedBox(height: 420, child: listBody),
            ],
          );
        }
        if (bounds.maxWidth >= 680) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ...header,
                    Expanded(child: listBody),
                  ],
                ),
              ),
              const SizedBox(width: PosSpace.lg),
              SizedBox(
                width: 270,
                child: ListView(
                  children: [
                    cartBar,
                    _suspendInput(_cart(context, refresh: () {})),
                  ],
                ),
              ),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...header,
            Expanded(child: listBody),
            cartBar,
          ],
        );
      },
    );
  }

  Widget _suspendInput(Widget child) => _benchmarkRunning
      ? ExcludeFocus(child: AbsorbPointer(child: child))
      : child;
}
