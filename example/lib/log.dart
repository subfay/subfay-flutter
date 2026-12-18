import 'dart:convert';

import 'package:material_ui/material_ui.dart';

enum LogKind { call, ok, error, info }

class LogLine {
  LogLine(this.kind, this.text) : at = DateTime.now();
  final DateTime at;
  final LogKind kind;
  final String text;
}

/// The log under every screen: each SDK call, its result and any error.
class FlowLog extends ChangeNotifier {
  final List<LogLine> lines = [];

  void write(LogKind kind, String text, [Object? data]) {
    lines.insert(0, LogLine(kind, data == null ? text : '$text\n${_format(data)}'));
    notifyListeners();
  }

  void clear() {
    lines.clear();
    notifyListeners();
  }

  /// Runs one SDK call; logs it and returns null on failure instead of throwing.
  Future<T?> run<T>(String label, Future<T> Function() call) async {
    write(LogKind.call, '→ $label');
    try {
      final result = await call();
      write(LogKind.ok, '✓ $label', result ?? 'done');
      return result;
    } catch (e) {
      write(LogKind.error, '✗ $label', e);
      return null;
    }
  }

  static String _format(Object data) {
    if (data is String) return data;
    try {
      return const JsonEncoder.withIndent('  ').convert(data);
    } catch (_) {
      return data.toString();
    }
  }
}

/// Shared by every screen.
final log = FlowLog();

class LogView extends StatelessWidget {
  const LogView({super.key});

  static const _colors = {
    LogKind.call: Colors.grey,
    LogKind.ok: Colors.green,
    LogKind.error: Colors.red,
    LogKind.info: Colors.blue,
  };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: log,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            const Text('Log', style: TextStyle(fontWeight: FontWeight.bold)),
            const Spacer(),
            TextButton(onPressed: log.clear, child: const Text('Clear')),
          ]),
          if (log.lines.isEmpty) const Text('Calls and their results show here.', style: TextStyle(color: Colors.grey)),
          for (final line in log.lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Text(
                '${line.at.toIso8601String().substring(11, 19)} ${line.text}',
                style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: _colors[line.kind]),
              ),
            ),
        ],
      ),
    );
  }
}
