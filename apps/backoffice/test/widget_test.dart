import 'package:flutter_test/flutter_test.dart';
import 'package:pos_backoffice/main.dart';

void main() {
  testWidgets('renders the backoffice bootstrap', (tester) async {
    await tester.pumpWidget(const App());
    expect(find.text('Kanghan Valley Back Office'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
