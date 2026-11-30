import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soqushield/screens/guide/guide_screen.dart';

void main() {
  testWidgets('ι Wallet guide omits the old project links', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: GuideScreen()));
    await tester.pumpAndSettle();
    expect(find.text('How to use ι Wallet'), findsOneWidget);

    final list = find.byType(Scrollable).first;
    for (var i = 0; i < 12; i++) {
      expect(find.byType(ExternalLinkRow), findsNothing);
      await tester.drag(list, const Offset(0, -300));
      await tester.pumpAndSettle();
    }
  });
}
