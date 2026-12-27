import 'package:flutter_test/flutter_test.dart';
import 'package:pos_mobile/main.dart';

void main() {
  testWidgets('renders the mobile bootstrap', (tester) async {
    await tester.pumpWidget(const App());
    expect(find.text('Kanghan Valley POS'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
