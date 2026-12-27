import 'package:material_ui/material_ui.dart';

void main() => runApp(const App());

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      title: 'Kanghan Valley Back Office',
      home: Scaffold(body: Center(child: Text('Kanghan Valley Back Office'))),
    );
  }
}
