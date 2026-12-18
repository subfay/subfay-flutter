import 'package:material_ui/material_ui.dart';

import 'log.dart';

/// One flow per screen: what it does, its inputs and buttons, and the log underneath.
class FlowScreen extends StatelessWidget {
  const FlowScreen({super.key, required this.title, required this.explanation, required this.children});

  final String title;
  final String explanation;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(explanation, style: const TextStyle(color: Colors.black54)),
          const SizedBox(height: 12),
          ...children.expand((w) => [w, const SizedBox(height: 8)]),
          const Divider(height: 32),
          const LogView(),
        ],
      ),
    );
  }
}

/// A button that runs one flow and is disabled while it runs.
class ActionButton extends StatefulWidget {
  const ActionButton(this.label, this.onPressed, {super.key});

  final String label;
  final Future<dynamic> Function() onPressed;

  @override
  State<ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<ActionButton> {
  bool _running = false;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: _running
          ? null
          : () async {
              setState(() => _running = true);
              try {
                await widget.onPressed();
              } finally {
                if (mounted) setState(() => _running = false);
              }
            },
      child: Text(widget.label),
    );
  }
}
