import 'package:flutter/widgets.dart';
import 'package:pos_design_system/pos_design_system.dart';

import 'local_sales.dart';

void main() => runApp(const App());

class App extends StatefulWidget {
  const App({
    super.key,
    this.openSalesSession = openFixtureSession,
    this.enableQaRunner = const bool.fromEnvironment('POS_FND03_AUTOMATED'),
    this.qaBenchmarkRead,
  });
  final SalesSessionOpener openSalesSession;
  final bool enableQaRunner;
  final QaBenchmarkRead? qaBenchmarkRead;

  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> {
  late final _qaRoutes = RouteObserver<ModalRoute<dynamic>>();

  @override
  Widget build(BuildContext context) => PosGallery(
    navigatorObservers: [
      if (widget.enableQaRunner) _qaRoutes,
    ],
    salesWorkspaceBuilder: (identity, request) => LocalSalesWorkspace(
      identity: identity,
      openSession: widget.openSalesSession,
      qaRoutes: widget.enableQaRunner ? _qaRoutes : null,
      qaBenchmarkRead: widget.qaBenchmarkRead,
      request: request,
    ),
  );
}
