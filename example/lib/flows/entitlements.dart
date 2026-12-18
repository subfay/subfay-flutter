import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:subfay/subfay.dart';

import '../flow_screen.dart';
import '../log.dart';

class EntitlementsScreen extends StatefulWidget {
  const EntitlementsScreen({super.key});

  @override
  State<EntitlementsScreen> createState() => _EntitlementsScreenState();
}

class _EntitlementsScreenState extends State<EntitlementsScreen> {
  final _key = TextEditingController(text: 'premium');
  StreamSubscription<List<String>>? _sub;
  List<String>? _live;

  @override
  void initState() {
    super.initState();
    _sub = Subfay.instance.entitlementsStream.listen((e) => setState(() => _live = e));
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FlowScreen(
      title: '3. Entitlements',
      explanation: 'Subfay\'s server decides what the user can access after checking each purchase with Apple or '
          'Google. The app only reads the answer; it never grants access itself.',
      children: [
        Text('From entitlementsStream: ${_live == null ? 'no update yet' : (_live!.isEmpty ? 'none' : _live!.join(', '))}'),
        TextField(controller: _key, decoration: const InputDecoration(labelText: 'Entitlement key')),
        ActionButton('Has entitlement?', () => log.run('hasEntitlement("${_key.text.trim()}")', () => Subfay.instance.hasEntitlement(_key.text.trim()))),
        ActionButton('All entitlements (cached)', () => log.run('getEntitlements()', Subfay.instance.getEntitlements)),
        ActionButton('Sync from server', () => log.run('syncEntitlements()', Subfay.instance.syncEntitlements)),
      ],
    );
  }
}
