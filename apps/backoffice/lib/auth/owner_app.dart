import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import '../products/owner_product_catalog.dart';
import '../catalog/owner_catalog_workspace.dart';
import 'owner_branch_label.dart';
import '../settings/owner_branch_settings.dart';
import '../settings/owner_branch_settings_panel.dart';
import '../employees/owner_employee_roster.dart';
import '../employees/owner_employee_roster_panel.dart';
import '../registers/owner_register_inventory.dart';
import '../registers/owner_register_inventory_panel.dart';
import '../stations/owner_station_inventory.dart';
import '../stations/owner_station_inventory_panel.dart';
import '../stations/owner_station_routes.dart';
import '../stations/owner_station_routes_panel.dart';
import 'owner_business_catalog.dart';
import 'owner_gateway.dart';
import 'owner_workspace_sections.dart';

enum _AccessStep {
  checking,
  signIn,
  emailCode,
  enroll,
  passkey,
  businesses,
  branches,
  office,
  signOutPending,
}

class OwnerApp extends StatefulWidget {
  const OwnerApp({super.key, required this.gateway});

  final OwnerGateway? gateway;

  @override
  State<OwnerApp> createState() => _OwnerAppState();
}

class _OwnerAppState extends State<OwnerApp> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _code = TextEditingController();
  final _businesses = <OwnerBusiness>[];
  final _branches = <OwnerStore>[];
  late final AppLifecycleListener _lifecycle;
  _AccessStep _step = _AccessStep.checking;
  Locale _locale = const Locale('lo');
  OwnerIdentity? _identity;
  OwnerStore? _selected;
  OwnerLoginStep? _login;
  OwnerEnrollment? _enrollment;
  OwnerBusiness? _business;
  String? _nextBusiness;
  String? _next;
  OwnerAuthIssue? _failure;
  bool _busy = false;
  bool _enrolled = false;
  bool _visible = true;
  bool _scopeNeedsCheck = false;
  bool _resumeWaiting = false;
  int _visibilityVersion = 0;

  OwnerGateway get _gateway => widget.gateway!;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: _hide,
      onShow: _resume,
      onResume: _resume,
    );
    if (widget.gateway != null) unawaited(_run(_restore));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _email.dispose();
    _password.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    if (_gateway.signOutPending) {
      _reset();
      _step = _AccessStep.signOutPending;
      return;
    }
    final version = _visibilityVersion;
    try {
      await _accept(await _gateway.identity());
      _scopeNeedsCheck = !_visible || version != _visibilityVersion;
    } on OwnerAuthFailure catch (error) {
      if (error.issue != OwnerAuthIssue.unauthorized) rethrow;
      if (_identity != null) _failure = error.issue;
      _reset();
    }
  }

  void _hide() {
    _visible = false;
    _visibilityVersion++;
    setState(() => _scopeNeedsCheck = true);
  }

  void _resume() {
    _visible = true;
    if (widget.gateway == null || !_scopeNeedsCheck) return;
    if (_busy) {
      _resumeWaiting = true;
      return;
    }
    _resumeWaiting = false;
    if (_identity != null) unawaited(_run(_restore));
  }

  Future<void> _startSignIn() => _run(() async {
    final email = _email.text.trim();
    final password = _password.text;
    if (email.isEmpty || password.isEmpty) {
      throw const OwnerAuthFailure(OwnerAuthIssue.denied);
    }
    _password.clear();
    _enrolled = false;
    final login = await _gateway.signIn(email, password);
    _login = login;
    _step = login is OwnerSetup ? _AccessStep.emailCode : _AccessStep.passkey;
  });

  Future<void> _checkCode() => _run(() async {
    final code = _code.text.trim();
    if (code.isEmpty) throw const OwnerAuthFailure(OwnerAuthIssue.denied);
    _code.clear();
    _enrollment = await _oneShot(
      () => _gateway.startEnrollment(_login! as OwnerSetup, code),
    );
    _step = _AccessStep.enroll;
  });

  Future<void> _createPasskey() => _run(() async {
    await _oneShot(() => _gateway.enrollPasskey(_enrollment!));
    _reset();
    _enrolled = true;
  });

  Future<void> _verifyPasskey() => _run(() async {
    await _oneShot(() => _gateway.verifyPasskey(_login! as OwnerAssertion));
    _login = null;
    _step = _AccessStep.checking;
    await _restore();
  });

  Future<T> _oneShot<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on OwnerAuthFailure catch (error) {
      if (error.issue != OwnerAuthIssue.passkey) _reset();
      rethrow;
    }
  }

  Future<void> _accept(OwnerIdentity identity) async {
    if (_identity case final previous?
        when previous.userId != identity.userId) {
      _reset();
      throw const OwnerAuthFailure(OwnerAuthIssue.unauthorized);
    }
    _identity = identity;
    if (_selected?.id != identity.store) _selected = null;
    if (identity.store != null) {
      _step = _AccessStep.office;
    } else {
      await _chooseBusinesses();
    }
  }

  Future<void> _chooseBusinesses() async {
    _step = _AccessStep.businesses;
    _business = null;
    _nextBusiness = null;
    _next = null;
    _businesses.clear();
    _branches.clear();
    await _readBusinesses();
  }

  Future<void> _readBusinesses({String? after}) async {
    final page = await _gateway.businesses(after: after);
    _businesses.addAll(page.items);
    _nextBusiness = page.next;
  }

  Future<void> _chooseBusiness(OwnerBusiness business) async {
    _step = _AccessStep.branches;
    _business = business;
    _next = null;
    _branches.clear();
    await _readBranches();
  }

  Future<void> _readBranches({String? after}) async {
    final business = _business;
    if (business == null) return;
    final page = await _gateway.stores(business, after: after);
    _branches.addAll(page.items);
    _next = page.next;
  }

  Future<void> _select(OwnerStore store) => _run(() async {
    final selected = await _gateway.selectStore(store.id);
    if (selected.store != store.id) {
      throw const OwnerAuthFailure(OwnerAuthIssue.denied);
    }
    final current = await _gateway.identity();
    if (current.userId != selected.userId || current.store != store.id) {
      throw const OwnerAuthFailure(OwnerAuthIssue.unauthorized);
    }
    await _accept(current);
    _selected = store;
  });

  Future<void> _signOut() => _run(() async {
    setState(() {
      _reset();
      _email.clear();
      _password.clear();
      _code.clear();
      _step = _AccessStep.signOutPending;
    });
    await _gateway.signOut();
    _reset();
  });

  void _reset() {
    _identity = null;
    _selected = null;
    _login = null;
    _enrollment = null;
    _businesses.clear();
    _branches.clear();
    _business = null;
    _nextBusiness = null;
    _next = null;
    _enrolled = false;
    _scopeNeedsCheck = false;
    _step = _AccessStep.signIn;
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy || !mounted) return;
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      await operation();
    } on OwnerAuthFailure catch (error) {
      if (error.issue == OwnerAuthIssue.unauthorized &&
          (_identity != null || _step == _AccessStep.passkey)) {
        _reset();
      }
      _failure = error.issue;
    } finally {
      if (mounted) setState(() => _busy = false);
      if (mounted && _visible && _resumeWaiting) {
        _resumeWaiting = false;
        _resume();
      }
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Kanghan Valley Back Office',
    locale: _locale,
    supportedLocales: PosLocale.supported,
    localizationsDelegates: PosLocale.delegates,
    theme: PosTheme.build(PosBrand.forest, Brightness.light, _locale),
    darkTheme: PosTheme.build(PosBrand.forest, Brightness.dark, _locale),
    home: Builder(
      builder: (context) => Scaffold(
        appBar: AppBar(
          title: const Text('Kanghan Valley'),
          actions: [
            PopupMenuButton<Locale>(
              tooltip: context.tr('ພາສາ', 'Language', 'ภาษา'),
              icon: const Icon(Icons.language),
              initialValue: _locale,
              onSelected: (locale) => setState(() => _locale = locale),
              itemBuilder: (_) => const [
                PopupMenuItem(value: Locale('lo'), child: Text('ລາວ')),
                PopupMenuItem(value: Locale('en'), child: Text('English')),
                PopupMenuItem(value: Locale('th'), child: Text('ไทย')),
              ],
            ),
          ],
        ),
        body: SafeArea(
          child: Align(
            alignment: _step == _AccessStep.office && !_scopeNeedsCheck
                ? Alignment.topCenter
                : Alignment.center,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth:
                    _step == _AccessStep.office &&
                        !_scopeNeedsCheck &&
                        widget.gateway is OwnerProductReader
                    ? PosLayout.desktop
                    : 504,
              ),
              child: ListView(
                // Keep the verified office anchored at the top while content
                // length and viewport change; shorter tabs must not recenter
                // the navigation controls. Login/setup keep their old layout.
                shrinkWrap: _step != _AccessStep.office || _scopeNeedsCheck,
                padding: const EdgeInsets.all(PosSpace.xl),
                children: _content(context),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  List<Widget> _content(BuildContext context) {
    if (widget.gateway == null) {
      return [
        Text(
          context.tr(
            'ເປີດ Back Office ຜ່ານ HTTPS',
            'Open Back Office over HTTPS.',
            'เปิด Back Office ผ่าน HTTPS',
          ),
        ),
      ];
    }
    final step =
        _scopeNeedsCheck &&
            (_step == _AccessStep.office ||
                _step == _AccessStep.businesses ||
                _step == _AccessStep.branches)
        ? _AccessStep.checking
        : _step;
    final content = switch (step) {
      _AccessStep.checking =>
        _busy
            ? <Widget>[]
            : [
                _button(
                  context.tr('ລອງອີກຄັ້ງ', 'Try again', 'ลองอีกครั้ง'),
                  () => _run(_restore),
                ),
              ],
      _AccessStep.signIn => _signInForm(context),
      _AccessStep.emailCode => [
        _title(
          context,
          context.tr('ຢືນຢັນອີເມວ', 'Verify email', 'ยืนยันอีเมล'),
        ),
        const SizedBox(height: PosSpace.lg),
        TextField(
          controller: _code,
          enabled: !_busy,
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: context.tr(
              'ລະຫັດຈາກອີເມວ',
              'Email code',
              'รหัสจากอีเมล',
            ),
          ),
          onSubmitted: (_) => unawaited(_checkCode()),
        ),
        const SizedBox(height: PosSpace.lg),
        _button(context.tr('ຢືນຢັນ', 'Verify', 'ยืนยัน'), _checkCode),
        _back(context),
      ],
      _AccessStep.enroll => [
        _title(
          context,
          context.tr('ສ້າງ passkey', 'Create a passkey', 'สร้าง passkey'),
        ),
        const SizedBox(height: PosSpace.lg),
        _button(
          context.tr('ສ້າງ passkey', 'Create passkey', 'สร้าง passkey'),
          _createPasskey,
        ),
        _back(context),
      ],
      _AccessStep.passkey => [
        _title(
          context,
          context.tr('ຢືນຢັນຕົວຕົນ', 'Verify your identity', 'ยืนยันตัวตน'),
        ),
        const SizedBox(height: PosSpace.lg),
        _button(
          context.tr('ໃຊ້ passkey', 'Use passkey', 'ใช้ passkey'),
          _verifyPasskey,
        ),
        _back(context),
      ],
      _AccessStep.businesses => _businessList(context),
      _AccessStep.branches => _storeList(context),
      _AccessStep.office => [
        _title(context, 'Back Office'),
        if (_selected case final store?) ...[
          const SizedBox(height: PosSpace.md),
          Text('${store.storeName} · ${store.tenantName}'),
        ] else if (_identity case OwnerIdentity(
          :final userId,
          store: final store?,
        )) ...[
          const SizedBox(height: PosSpace.md),
          OwnerBranchLabel(
            key: ValueKey((userId, store)),
            store: store,
            reader: switch (widget.gateway) {
              final OwnerStoreProfileReader profiles => profiles,
              _ => null,
            },
          ),
        ],
        const SizedBox(height: PosSpace.lg),
        _button(
          context.tr('ປ່ຽນສາຂາ', 'Change branch', 'เปลี่ยนสาขา'),
          () => _run(_chooseBusinesses),
        ),
        _signOutButton(context),
        if (_identity case OwnerIdentity(
          :final userId,
          store: final selectedStore?,
        ))
          OwnerWorkspaceSections(
            key: ValueKey((
              OwnerWorkspaceSections,
              userId,
              selectedStore,
              widget.gateway,
            )),
            catalog: switch (widget.gateway) {
              final OwnerProductReader reader => OwnerCatalogWorkspace(
                key: ValueKey(selectedStore),
                reader: reader,
                scope: selectedStore,
                branchLabel: _selected?.storeName,
                businessLabel: _selected?.tenantName,
              ),
              _ => null,
            },
            production: [
              if (widget.gateway case final OwnerStationInventoryReader reader)
                OwnerStationInventoryPanel(
                  key: ValueKey((
                    OwnerStationInventoryPanel,
                    userId,
                    selectedStore,
                    reader,
                  )),
                  scope: selectedStore,
                  reader: reader,
                ),
              if (widget.gateway case final OwnerStationRoutesReader reader)
                OwnerStationRoutesPanel(
                  key: ValueKey((
                    OwnerStationRoutesPanel,
                    userId,
                    selectedStore,
                    reader,
                  )),
                  scope: selectedStore,
                  reader: reader,
                ),
            ],
            branch: [
              if (widget.gateway case final OwnerEmployeeRosterReader reader)
                OwnerEmployeeRosterPanel(
                  key: ValueKey((
                    OwnerEmployeeRosterPanel,
                    userId,
                    selectedStore,
                    reader,
                  )),
                  scope: selectedStore,
                  reader: reader,
                ),
              if (widget.gateway case final OwnerBranchSettingsReader reader)
                OwnerBranchSettingsPanel(
                  key: ValueKey((
                    OwnerBranchSettingsPanel,
                    userId,
                    selectedStore,
                    reader,
                  )),
                  store: selectedStore,
                  reader: reader,
                ),
              if (widget.gateway case final OwnerRegisterInventoryReader reader)
                OwnerRegisterInventoryPanel(
                  key: ValueKey((
                    OwnerRegisterInventoryPanel,
                    userId,
                    selectedStore,
                    reader,
                  )),
                  scope: selectedStore,
                  reader: reader,
                ),
            ],
          ),
      ],
      _AccessStep.signOutPending => [
        _title(
          context,
          context.tr(
            'ລໍຖ້າຢືນຢັນການອອກຈາກລະບົບ',
            'Awaiting sign-out confirmation',
            'รอยืนยันการออกจากระบบ',
          ),
        ),
        const SizedBox(height: PosSpace.lg),
        _button(
          context.tr(
            'ລອງອອກຈາກລະບົບອີກຄັ້ງ',
            'Retry sign-out',
            'ลองออกจากระบบอีกครั้ง',
          ),
          _signOut,
        ),
      ],
    };
    return [
      if (_busy) const LinearProgressIndicator(),
      if (_failure case final issue?)
        Padding(
          padding: const EdgeInsets.only(bottom: PosSpace.md),
          child: Semantics(
            liveRegion: true,
            child: Text(
              _errorText(context, issue),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ),
      ...content,
    ];
  }

  List<Widget> _signInForm(BuildContext context) => [
    _title(
      context,
      context.tr('ເຈົ້າຂອງເຂົ້າລະບົບ', 'Owner sign-in', 'เจ้าของเข้าสู่ระบบ'),
    ),
    const SizedBox(height: PosSpace.lg),
    if (_enrolled)
      Text(
        context.tr(
          'ສ້າງ passkey ແລ້ວ. ກະລຸນາເຂົ້າລະບົບອີກຄັ້ງ.',
          'Passkey created. Sign in to continue.',
          'สร้าง passkey แล้ว เข้าสู่ระบบเพื่อดำเนินการต่อ',
        ),
      ),
    TextField(
      controller: _email,
      enabled: !_busy,
      keyboardType: TextInputType.emailAddress,
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(
        labelText: context.tr('ອີເມວ', 'Email', 'อีเมล'),
      ),
    ),
    const SizedBox(height: PosSpace.md),
    TextField(
      controller: _password,
      enabled: !_busy,
      obscureText: true,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        labelText: context.tr('ລະຫັດຜ່ານ', 'Password', 'รหัสผ่าน'),
      ),
      onSubmitted: (_) => unawaited(_startSignIn()),
    ),
    const SizedBox(height: PosSpace.lg),
    _button(context.tr('ເຂົ້າລະບົບ', 'Sign in', 'เข้าสู่ระบบ'), _startSignIn),
  ];

  List<Widget> _businessList(BuildContext context) => [
    _title(
      context,
      context.tr('ເລືອກທຸລະກິດ', 'Select a business', 'เลือกธุรกิจ'),
    ),
    const SizedBox(height: PosSpace.md),
    if (_businesses.isEmpty && !_busy && _failure == null)
      Text(
        context.tr(
          'ບັນຊີນີ້ຍັງບໍ່ມີທຸລະກິດທີ່ເປີດໃຊ້',
          'This account has no active businesses.',
          'บัญชีนี้ไม่มีธุรกิจที่เปิดใช้งาน',
        ),
      ),
    for (final business in _businesses)
      ListTile(
        title: Text(business.name),
        trailing: const Icon(Icons.chevron_right),
        onTap: _busy ? null : () => _run(() => _chooseBusiness(business)),
      ),
    if (_nextBusiness case final after?)
      _button(
        context.tr('ເບິ່ງທຸລະກິດເພີ່ມ', 'More businesses', 'ธุรกิจเพิ่มเติม'),
        () => _run(() => _readBusinesses(after: after)),
      ),
    if (_businesses.isEmpty || _failure != null)
      TextButton(
        onPressed: _busy ? null : () => _run(_chooseBusinesses),
        child: Text(
          context.tr('ໂຫຼດທຸລະກິດຄືນ', 'Reload businesses', 'โหลดธุรกิจใหม่'),
        ),
      ),
    _signOutButton(context),
  ];

  List<Widget> _storeList(BuildContext context) => [
    _title(context, context.tr('ເລືອກສາຂາ', 'Select a branch', 'เลือกสาขา')),
    if (_business case final business?) Text(business.name),
    const SizedBox(height: PosSpace.md),
    if (_branches.isEmpty && !_busy && _failure == null)
      Text(
        context.tr(
          'ບັນຊີນີ້ຍັງບໍ່ມີສາຂາທີ່ເປີດໃຊ້',
          'This account has no active branches.',
          'บัญชีนี้ไม่มีสาขาที่เปิดใช้งาน',
        ),
      ),
    for (final branch in _branches)
      ListTile(
        title: Text(branch.storeName),
        subtitle: Text(branch.tenantName),
        trailing: const Icon(Icons.chevron_right),
        onTap: _busy ? null : () => _select(branch),
      ),
    if (_next case final after?)
      _button(
        context.tr('ເບິ່ງສາຂາເພີ່ມ', 'More branches', 'สาขาเพิ่มเติม'),
        () => _run(() => _readBranches(after: after)),
      ),
    if (_branches.isEmpty || _failure != null)
      TextButton(
        onPressed: _busy || _business == null
            ? null
            : () => _run(() => _chooseBusiness(_business!)),
        child: Text(
          context.tr('ໂຫຼດສາຂາຄືນ', 'Reload branches', 'โหลดสาขาใหม่'),
        ),
      ),
    TextButton(
      onPressed: _busy ? null : () => _run(_chooseBusinesses),
      child: Text(
        context.tr('ປ່ຽນທຸລະກິດ', 'Change business', 'เปลี่ยนธุรกิจ'),
      ),
    ),
    _signOutButton(context),
  ];

  Widget _title(BuildContext context, String label) =>
      Text(label, style: Theme.of(context).textTheme.headlineSmall);

  Widget _button(String label, VoidCallback action) =>
      FilledButton(onPressed: _busy ? null : action, child: Text(label));

  Widget _back(BuildContext context) => TextButton(
    onPressed: _busy
        ? null
        : () => setState(() {
            _code.clear();
            _reset();
          }),
    child: Text(context.tr('ກັບຄືນ', 'Back', 'ย้อนกลับ')),
  );

  Widget _signOutButton(BuildContext context) => TextButton(
    onPressed: _busy ? null : _signOut,
    child: Text(context.tr('ອອກຈາກລະບົບ', 'Sign out', 'ออกจากระบบ')),
  );

  String _errorText(BuildContext context, OwnerAuthIssue issue) =>
      switch (issue) {
        OwnerAuthIssue.unauthorized => context.tr(
          'ກວດເບິ່ງຂໍ້ມູນ ແລ້ວລອງເຂົ້າລະບົບອີກຄັ້ງ',
          'Check your details and sign in again.',
          'ตรวจสอบข้อมูลและเข้าสู่ระบบอีกครั้ง',
        ),
        OwnerAuthIssue.denied => context.tr(
          'ກວດເບິ່ງຂໍ້ມູນ ຫຼື ສິດເຂົ້າໃຊ້ສາຂາ',
          'Check your details or branch access.',
          'ตรวจสอบข้อมูลหรือสิทธิ์เข้าสาขา',
        ),
        OwnerAuthIssue.unavailable => context.tr(
          'ກວດເບິ່ງການເຊື່ອມຕໍ່ ແລ້ວລອງອີກຄັ້ງ',
          'Check your connection and try again.',
          'ตรวจสอบการเชื่อมต่อแล้วลองอีกครั้ง',
        ),
        OwnerAuthIssue.storageUnavailable => context.tr(
          'ໃຊ້ບ່ອນຈື່ສະຖານະຂອງເບຣົາເຊີບໍ່ໄດ້',
          'Browser session storage is unavailable.',
          'พื้นที่จัดเก็บเซสชันของเบราว์เซอร์ใช้งานไม่ได้',
        ),
        OwnerAuthIssue.passkey => context.tr(
          'ໃຊ້ passkey ບໍ່ໄດ້. ກະລຸນາລອງອີກຄັ້ງ.',
          'Could not use a passkey. Try again.',
          'ใช้ passkey ไม่ได้ ลองอีกครั้ง',
        ),
        OwnerAuthIssue.rateLimited => context.tr(
          'ລອງຫຼາຍຄັ້ງແລ້ວ ກະລຸນາລໍຖ້າ',
          'Too many attempts. Wait before trying again.',
          'ลองหลายครั้งแล้ว กรุณารอก่อนลองใหม่',
        ),
      };
}
