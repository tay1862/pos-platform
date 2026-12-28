import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_localization/pos_localization.dart';

import 'auth/device_api.dart';
import 'auth/device_app.dart';
import 'auth/device_credentials.dart';
import 'auth/device_session.dart';
import 'local_sales.dart';

void main() {
  const origin = String.fromEnvironment('POS_API_ORIGIN');
  if (origin.isEmpty) {
    runApp(const App());
    return;
  }
  if (!Platform.isAndroid && !Platform.isIOS) {
    runApp(const _DeviceConfigurationError());
    return;
  }

  WidgetsFlutterBinding.ensureInitialized();
  try {
    final api = HttpDeviceApi(origin);
    runApp(
      NativeDeviceApp(
        session: DeviceSession(api, SecureDeviceCredentials(api.origin)),
        platform: Platform.isAndroid ? 'android' : 'ios',
        close: api.close,
      ),
    );
  } on FormatException {
    runApp(const _DeviceConfigurationError());
  }
}

class App extends StatelessWidget {
  const App({super.key, this.openSalesSession = openFixtureSession});
  final SalesSessionOpener openSalesSession;

  @override
  Widget build(BuildContext context) => PosGallery(
    salesWorkspaceBuilder: (identity, request) => LocalSalesWorkspace(
      identity: identity,
      openSession: openSalesSession,
      request: request,
    ),
  );
}

class _DeviceConfigurationError extends StatelessWidget {
  const _DeviceConfigurationError();

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: const Locale('lo'),
    supportedLocales: PosLocale.supported,
    localizationsDelegates: PosLocale.delegates,
    home: Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(PosSpace.xl),
            child: Builder(
              builder: (context) => Text(
                context.tr(
                  'ຕັ້ງຄ່າ HTTPS ສຳລັບ POS ໃນ Android ຫຼື iPhone',
                  'Configure the HTTPS POS connection on Android or iPhone.',
                  'ตั้งค่าการเชื่อมต่อ HTTPS ของ POS บน Android หรือ iPhone',
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
