import 'package:material_ui/material_ui.dart';
import 'package:subfay/subfay.dart';

import '../flow_screen.dart';
import '../log.dart';

class IdentifyScreen extends StatefulWidget {
  const IdentifyScreen({super.key});

  @override
  State<IdentifyScreen> createState() => _IdentifyScreenState();
}

class _IdentifyScreenState extends State<IdentifyScreen> {
  final _userId = TextEditingController();

  @override
  Widget build(BuildContext context) {
    return FlowScreen(
      title: '2. Identify',
      explanation: 'Pass your own user id after sign-in. The same id on another device or platform is the same '
          'customer. Identify also loads the user\'s entitlements.',
      children: [
        TextField(controller: _userId, decoration: const InputDecoration(labelText: 'Your user id, e.g. user-42')),
        ActionButton('Identify', () => log.run('identify("${_userId.text.trim()}")', () async {
              final customer = await Subfay.instance.identify(externalUserId: _userId.text.trim());
              return customer.toJson();
            })),
        ActionButton('Current customer', () => log.run('getCurrentCustomer()', () async {
              return (await Subfay.instance.getCurrentCustomer())?.toJson();
            })),
        ActionButton('Log out', () => log.run('logout()', Subfay.instance.logout)),
      ],
    );
  }
}
