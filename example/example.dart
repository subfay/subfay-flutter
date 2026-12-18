// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:subfay/subfay.dart';

/// Minimal usage of the Subfay Flutter SDK.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Subfay.instance.configure(
    apiKey: 'pk_live_xxxxx',
    environment: Environment.production,
  );

  // After your own sign-in, with your stable user id.
  await Subfay.instance.identify('user_123');

  runApp(const MaterialApp(home: Home()));
}

class Home extends StatelessWidget {
  const Home({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<String>>(
      valueListenable: Subfay.instance.entitlements,
      builder: (context, keys, _) {
        if (keys.contains('premium')) {
          return const Scaffold(body: Center(child: Text('Premium unlocked')));
        }
        return Scaffold(
          body: SubfayPaywall(
            onPurchase: (result) {
              if (result is PurchaseSucceeded) debugPrint('Bought');
            },
            fallback: const Center(child: Text('No paywall set in the dashboard yet.')),
          ),
        );
      },
    );
  }
}
