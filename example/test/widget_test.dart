import 'package:flutter_test/flutter_test.dart';
import 'package:subfay_example/main.dart';

void main() {
  testWidgets('lists every flow and locks all but Configure', (tester) async {
    await tester.pumpWidget(const SubfaySampleApp());

    for (final title in ['1. Configure', '2. Identify', '3. Entitlements', '4. Paywall', '5. Purchase', '6. Restore', '7. Balances']) {
      expect(find.text(title), findsOneWidget);
    }

    await tester.tap(find.text('2. Identify'));
    await tester.pumpAndSettle();
    expect(find.text('2. Identify'), findsOneWidget); // still on the list: locked

    await tester.tap(find.text('1. Configure'));
    await tester.pumpAndSettle();
    expect(find.text('Publishable key'), findsOneWidget);
  });
}
