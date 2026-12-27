import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pos_mobile/printer_diagnostic_main.dart';

void main() {
  testWidgets(
    'diagnostic starts disconnected and cannot send without preview and confirmation',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const PrinterDiagnosticApp());
      expect(find.text('TEST ONLY / NOT A SALE'), findsOneWidget);
      expect(find.text('LAN · private IPv4'), findsOneWidget);
      final send = find.widgetWithText(FilledButton, 'ສົ່ງ TEST ONLY 1 ໃບ');
      await tester.scrollUntilVisible(
        send,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(send, findsOneWidget);
      expect(tester.widget<FilledButton>(send).onPressed, isNull);
      expect(tester.takeException(), isNull);
    },
  );
}
