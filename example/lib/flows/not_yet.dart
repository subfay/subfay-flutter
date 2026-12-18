import 'package:material_ui/material_ui.dart';

import '../flow_screen.dart';

/// A flow the Flutter SDK does not have yet. When the SDK adds it, replace this
/// screen with a real one in lib/flows/ and flip `available` in main.dart.
class NotYetScreen extends StatelessWidget {
  const NotYetScreen({super.key, required this.title, required this.whatItWillDo, required this.sdkCalls});

  final String title;
  final String whatItWillDo;
  final List<String> sdkCalls;

  @override
  Widget build(BuildContext context) {
    return FlowScreen(
      title: title,
      explanation: whatItWillDo,
      children: [
        const Card(
          child: Padding(
            padding: EdgeInsets.all(12),
            child: Text('Not yet available in the Subfay Flutter SDK. This screen is ready for it and will run '
                'the flow once the SDK adds these calls.'),
          ),
        ),
        Text('Coming: ${sdkCalls.join(', ')}', style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
      ],
    );
  }
}
