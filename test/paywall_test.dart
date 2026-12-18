import 'dart:convert';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:subfay/subfay.dart';

import 'fakes.dart';

const plans = [
  OfferingPlan(identifier: 'basic', displayName: 'Basic', grade: 1, products: [
    OfferingPlanProduct(storeProductId: 'basic_m'),
  ]),
  OfferingPlan(identifier: 'pro', displayName: 'Pro', grade: 2, promoBadge: 'Popular', products: [
    OfferingPlanProduct(storeProductId: 'pro_m'),
  ]),
  OfferingPlan(identifier: 'lite', displayName: 'Lite', grade: 0, products: [
    OfferingPlanProduct(storeProductId: 'lite_m'),
  ]),
];

StoreProduct price(String id, String shown) =>
    StoreProduct(id: id, title: id, description: '', displayPrice: shown, price: 1, isSubscription: true);

CurrentOffering offering({Map<String, Object?>? config, CurrentPlanInfo? current}) => CurrentOffering(
      currentPlan: current,
      plans: plans,
      paywall: PaywallInfo(template: 'comparison', config: config == null ? null : jsonEncode(config)),
    );

const links = {'termsUrl': 'https://example.com/terms', 'privacyUrl': 'https://example.com/privacy'};

void main() {
  group('PaywallConfig', () {
    test('parses v1, ignores unknown fields, falls back on a newer version', () {
      final c = PaywallConfig.parse(jsonEncode({
        'version': 1,
        'template': 'single',
        'theme': {'primaryColor': '#FF0000', 'cornerRadius': 20, 'unknown': true},
        'content': {
          'title': 'Go Pro',
          'features': [
            {'icon': '*', 'text': 'No ads'}
          ],
          'showFooter': false,
          'footer': {...links, 'disclaimer': 'Renews monthly'}
        },
        'planOverrides': {
          'pro': {'badge': 'Best'}
        },
        'extra': [1, 2]
      }))!;
      expect(c.template, 'single');
      expect(c.theme.primaryColor, '#FF0000');
      expect(c.theme.cornerRadius, 20);
      expect(c.content.features.single.text, 'No ads');
      expect(c.content.footer.termsUrl, links['termsUrl']);
      expect(c.planOverrides['pro']!.badge, 'Best');
      expect(PaywallConfig.parse('{"version":2}'), isNull);
      expect(PaywallConfig.parse('not json'), isNull);
      expect(PaywallConfig.parse(''), isNull);
      expect(PaywallConfig.parse('{"theme": "wrong type"}')!.theme.primaryColor, '#6366F1');
    });
  });

  group('PaywallState', () {
    test('no price means the plan cannot be bought', () {
      var s = PaywallState(
          offering: offering(config: {
        'content': {'footer': links}
      }));
      expect(s.selectedPlan!.identifier, 'basic');
      expect(s.canPurchase, isFalse);
      s = s.withPrices({'basic_m': price('basic_m', '₺49,99')});
      expect(s.canPurchase, isTrue);
      expect(s.price(s.selectedPlan!), '₺49,99');
    });

    test('highlight is the first selection; current plan is not selectable; labels follow grade', () {
      final s = PaywallState(
        offering: offering(
          config: {
            'content': {'highlightPlanIdentifier': 'pro', 'ctaLabel': 'Start'}
          },
          current: const CurrentPlanInfo(identifier: 'basic', grade: 1),
        ),
        prices: {'pro_m': price('pro_m', '\$9'), 'basic_m': price('basic_m', '\$5'), 'lite_m': price('lite_m', '\$2')},
      );
      expect(s.selectedPlanIdentifier, 'pro');
      expect(s.ctaLabel, 'Upgrade');
      expect(s.status(plans[0]), PlanStatus.current);
      expect(s.status(plans[1]), PlanStatus.upgrade);
      expect(s.status(plans[2]), PlanStatus.downgrade);
      expect(identical(s.selecting(plans[0]), s), isTrue);
      final lite = s.selecting(plans[2]);
      expect(lite.ctaLabel, 'Downgrade');
      expect(lite.isSelected(plans[2]), isTrue);
      expect(s.badge(plans[1]), 'Popular');
    });

    test('legal links: only http(s); missing ones are reported for subscriptions', () {
      var s = PaywallState(
          offering: offering(config: {
        'content': {
          'footer': {'termsUrl': 'javascript:alert(1)', 'privacyUrl': 'https://example.com/p'}
        }
      }));
      expect(s.termsUrl, isNull);
      expect(s.privacyUrl, 'https://example.com/p');
      expect(s.isMissingLegalLinks, isTrue);
      s = PaywallState(
          offering: offering(config: {
        'content': {'footer': links}
      }));
      expect(s.isMissingLegalLinks, isFalse);
    });

    test('no config means no paywall', () {
      expect(PaywallState(offering: offering()).hasPaywall, isFalse);
      expect(PaywallState().hasPaywall, isFalse);
    });
  });

  group('SubfayPaywall', () {
    testWidgets('shows store prices and the legal links even with the footer hidden', (tester) async {
      final opened = <Uri>[];
      final state = PaywallState(
        offering: offering(config: {
          'content': {
            'title': 'Go Pro',
            'showFooter': false,
            'footer': {...links, 'disclaimer': 'Hidden text'}
          }
        }),
        prices: {'basic_m': price('basic_m', '₺49,99')},
      );
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SubfayPaywall(state: state, onOpenUrl: (u) async => opened.add(u))),
      ));
      expect(find.text('Go Pro'), findsOneWidget);
      expect(find.text('₺49,99'), findsOneWidget);
      expect(find.text('\u2014'), findsNWidgets(2)); // pro and lite have no store price
      expect(find.text('Hidden text'), findsNothing);
      await tester.tap(find.text('Terms of Use'));
      await tester.tap(find.text('Privacy Policy'));
      expect(opened.map((u) => u.toString()), [links['termsUrl'], links['privacyUrl']]);
    });

    testWidgets('the buy button is off until the selected plan has a price', (tester) async {
      final state = PaywallState(
          offering: offering(config: {
        'content': {'footer': links}
      }));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SubfayPaywall(state: state))));
      final button = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(button.onPressed, isNull);
    });

    testWidgets('shows the fallback when the dashboard has no paywall', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SubfayPaywall(state: PaywallState(offering: offering()), fallback: const Text('mine'))),
      ));
      expect(find.text('mine'), findsOneWidget);
    });

    testWidgets('buying goes through the server before the store purchase is finished', (tester) async {
      final server = FakeServer()..standard();
      server.data('POST', '/iap/validate', {'isValid': true});
      final store = FakeStore()..outcome = StorePurchaseSuccess(tx('basic_m', 'tok'));
      await tester.runAsync(() async {
        await Subfay.instance.configure(
          apiKey: 'pk_live_test',
          options: const ConfigOptions(logLevel: LogLevel.none),
          storage: MemoryStorage(),
          httpClient: server.client,
          store: store,
        );
        await Subfay.instance.identify('user_1');
      });
      PurchaseResult? got;
      final state = PaywallState(
        offering: offering(config: {
          'content': {'footer': links}
        }),
        prices: {'basic_m': price('basic_m', '\$5')},
      );
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SubfayPaywall(state: state, onPurchase: (r) => got = r)),
      ));
      await tester.runAsync(() async {
        await tester.tap(find.byType(FilledButton));
        for (var i = 0; i < 20 && got == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pump();
      expect(got, isA<PurchaseSucceeded>());
      expect(server.calls('POST', '/iap/validate').single.body!['transactionId'], 'com.example.app|basic_m|tok');
      expect(store.finished, [('tok', false)]);
      await tester.runAsync(Subfay.instance.reset);
    });
  });

  test('hexColor', () {
    expect(hexColor('#FFF', Colors.black), const Color(0xFFFFFFFF));
    expect(hexColor('#336699', Colors.black), const Color(0xFF336699));
    expect(hexColor('nope', Colors.black), Colors.black);
  });
}
