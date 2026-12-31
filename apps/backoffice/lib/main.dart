import 'package:flutter/widgets.dart';
import 'package:pos_design_system/pos_design_system.dart';

import 'auth/owner_app.dart';
import 'auth/owner_gateway_stub.dart'
    if (dart.library.js_interop) 'auth/owner_gateway_web.dart';

void main() {
  const live = bool.fromEnvironment('POS_OWNER_LIVE');
  runApp(live ? OwnerApp(gateway: createOwnerGateway()) : const App());
}

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) => const PosGallery(backOffice: true);
}
