import 'package:material_ui/material_ui.dart';
import 'package:subfay/subfay.dart';

import '../config.dart';
import '../flow_screen.dart';
import '../log.dart';

class ConfigureScreen extends StatefulWidget {
  const ConfigureScreen({super.key, required this.onConfigured});

  final VoidCallback onConfigured;

  @override
  State<ConfigureScreen> createState() => _ConfigureScreenState();
}

class _ConfigureScreenState extends State<ConfigureScreen> {
  final _key = TextEditingController(text: SampleConfig.apiKey);
  final _baseUrl = TextEditingController(text: SampleConfig.baseUrl);
  Environment _environment = SampleConfig.environment;

  @override
  Widget build(BuildContext context) {
    return FlowScreen(
      title: '1. Configure',
      explanation: 'Call once at startup with your publishable key (pk_test_ for Sandbox, pk_live_ for Production). '
          'Never put an sk_ key in an app: secret keys belong on your server.',
      children: [
        TextField(controller: _key, decoration: const InputDecoration(labelText: 'Publishable key')),
        DropdownButton<Environment>(
          value: _environment,
          items: [for (final e in Environment.values) DropdownMenuItem(value: e, child: Text(e.name))],
          onChanged: (e) => setState(() => _environment = e ?? _environment),
        ),
        TextField(controller: _baseUrl, decoration: const InputDecoration(labelText: 'Base URL (empty = Subfay API)')),
        ActionButton('Configure', () async {
          final key = _key.text.trim();
          if (!key.startsWith('pk_')) {
            log.write(LogKind.error, 'Use a publishable key (pk_…). An sk_ key in an app can be read by anyone.');
            return;
          }
          final baseUrl = _baseUrl.text.trim();
          final done = await log.run('configure(${_environment.name})', () async {
            await Subfay.instance.configure(
              apiKey: key,
              environment: _environment,
              options: ConfigOptions(baseURL: baseUrl.isEmpty ? null : baseUrl, logLevel: LogLevel.debug),
            );
            return 'configured';
          });
          if (done != null) widget.onConfigured();
        }),
      ],
    );
  }
}
