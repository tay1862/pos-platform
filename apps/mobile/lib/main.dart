import 'package:flutter/widgets.dart';
import 'package:pos_design_system/pos_design_system.dart';

import 'local_sales.dart';

void main() => runApp(const App());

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
