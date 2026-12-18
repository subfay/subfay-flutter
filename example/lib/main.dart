import 'package:material_ui/material_ui.dart';

import 'flows/configure.dart';
import 'flows/entitlements.dart';
import 'flows/identify.dart';
import 'flows/not_yet.dart';

void main() => runApp(const SubfaySampleApp());

class SubfaySampleApp extends StatelessWidget {
  const SubfaySampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Subfay Sample',
      theme: ThemeData(colorSchemeSeed: Colors.indigo),
      home: const HomeScreen(),
    );
  }
}

class _Flow {
  const _Flow(this.title, this.subtitle, this.build, {this.available = true});
  final String title;
  final String subtitle;
  final Widget Function(VoidCallback onConfigured) build;
  final bool available;
}

/// The list of flows. Each opens its own screen; all but Configure wait until the SDK is configured.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _configured = false;

  late final List<_Flow> _flows = [
    _Flow('1. Configure', 'Publishable key and environment', (done) => ConfigureScreen(onConfigured: done)),
    _Flow('2. Identify', 'Your user id ↔ Subfay customer', (_) => const IdentifyScreen()),
    _Flow('3. Entitlements', 'What this user can access', (_) => const EntitlementsScreen()),
    _Flow('4. Paywall', 'Current offering from the dashboard', available: false, (_) => const NotYetScreen(
          title: '4. Paywall',
          whatItWillDo: 'Loads the current offering and draws the paywall designed in the dashboard, with store prices.',
          sdkCalls: ['getCurrentOffering()', 'SubfayPaywall widget'],
        )),
    _Flow('5. Purchase', 'Buy a product, server validates', available: false, (_) => const NotYetScreen(
          title: '5. Purchase',
          whatItWillDo: 'Opens the store sheet with the Subfay customer id as appAccountToken / obfuscatedAccountId, '
              'sends the purchase to Subfay, which checks it with Apple or Google, and finishes the transaction only '
              'if it is valid.',
          sdkCalls: ['purchase(product)', 'validatePurchase(receipt)'],
        )),
    _Flow('6. Restore', 'Send the store\'s purchases to Subfay', available: false, (_) => const NotYetScreen(
          title: '6. Restore',
          whatItWillDo: 'Reads what the store has for this account and sends it to Subfay. Stores require a Restore button.',
          sdkCalls: ['restorePurchases()'],
        )),
    _Flow('7. Balances', 'Consumable balances and consume', available: false, (_) => const NotYetScreen(
          title: '7. Balances',
          whatItWillDo: 'Shows consumable balances (coins, credits) and spends them with an idempotency key, so a '
              'retry does not spend twice.',
          sdkCalls: ['getBalances()', 'consume(productId, amount, idempotencyKey)'],
        )),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Subfay Sample')),
      body: ListView(
        children: [
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Run each Subfay flow on its own. Start with Configure.'),
          ),
          for (final (i, flow) in _flows.indexed)
            ListTile(
              title: Text(flow.title),
              subtitle: Text(flow.available ? flow.subtitle : '${flow.subtitle} · not in the SDK yet'),
              enabled: i == 0 || _configured,
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => flow.build(() => setState(() => _configured = true)),
              )),
            ),
        ],
      ),
    );
  }
}
