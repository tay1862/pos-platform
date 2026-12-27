import 'dart:io';

import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_design_system/pos_design_system.dart';
import 'package:pos_local_store/pos_local_store.dart';
import 'package:pos_mobile/local_sales.dart';
import 'package:pos_mobile/main.dart';

void main() {
  testWidgets(
    'Entry point renders actual cached Lao catalog and retained draft',
    (tester) async {
      final dir = await tester.runAsync(
        () => Directory.systemTemp.createTemp('pos-app-test-'),
      );
      final scope = LocalScope(
        '20000000-0000-4000-8000-000000000001',
        '20000000-0000-4000-8000-000000000002',
        '20000000-0000-4000-8000-000000000003',
      );
      const draft = '20000000-0000-4000-8000-000000000004';
      final session = await tester.runAsync(() async {
        final store = SyntheticLocalStore.open(
          File('${dir!.path}/fixture.sqlite'),
          scope,
        );
        await store.ensureCatalog(157);
        await store.resumeOrCreateDraft(draft);
        final product = (await store.search('fixture-0001')).single;
        await store.addLine(
          draftId: draft,
          lineId: '20000000-0000-4000-8000-000000000005',
          productId: product.id,
          quantity: 2,
        );
        await store.setDraftTarget(draft, newName: 'ທົດລອງ 1');
        return LocalSalesSession.open(store, draft, 157);
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      try {
        await tester.pumpWidget(App(openSalesSession: (_) async => session!));
        await tester.pumpAndSettle();
        expect(find.text('Kanghan Valley'), findsOneWidget);
        expect(find.text('ແກລເລີຣີຕົວຢ່າງ'), findsOneWidget);
        expect(find.text('ຮ່າງບິນ ທົດລອງ 1'), findsOneWidget);
        expect(find.text('2 ລາຍການ'), findsOneWidget);
        expect(find.byType(PosProductCard), findsWidgets);
        expect(find.byType(LocalSalesWorkspace), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        // Native SQLite isolate shutdown needs real async I/O, not widget
        // fake-time microtasks. Close first; the view's close is idempotent.
        await tester.runAsync(() => session!.close());
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(() => dir!.delete(recursive: true));
      }
    },
  );
}
