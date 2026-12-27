import 'package:flutter/widgets.dart';
import 'package:pos_design_system/pos_design_system.dart';

void main() => runApp(const App());

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) => const PosGallery(backOffice: true);
}
