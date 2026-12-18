import 'package:subfay/subfay.dart';

/// What the Configure screen starts with. Put your publishable key here, or pass
/// it at run time: flutter run --dart-define=SUBFAY_API_KEY=pk_test_...
class SampleConfig {
  static const apiKey = String.fromEnvironment('SUBFAY_API_KEY', defaultValue: 'pk_test_your_key_here');
  static const baseUrl = String.fromEnvironment('SUBFAY_BASE_URL');
  static const environment = Environment.sandbox;
}
