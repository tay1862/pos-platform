import 'package:flutter_test/flutter_test.dart';
import 'package:pos_mobile/main.dart';

void main() {
  testWidgets('Entry point renders the Lao gallery', (tester) async {
    await tester.pumpWidget(const App());
    await tester.pumpAndSettle();
    expect(find.text('Kanghan Valley'), findsOneWidget);
    expect(find.text('ແກລເລີຣີຕົວຢ່າງ'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
