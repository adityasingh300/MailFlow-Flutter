import 'package:flutter/foundation.dart';

/// Central application configuration and platform capability helpers.
class AppConfig {
  /// Google OAuth 2.0 Client ID. Override at build/run time via:
  /// `--dart-define=GOOGLE_CLIENT_ID=your-client-id.apps.googleusercontent.com`
  static const String googleClientId = String.fromEnvironment(
    'GOOGLE_CLIENT_ID',
    defaultValue:
        '787471915530-sg4ul6fm6s1paqabljmksi9c61cf4c77.apps.googleusercontent.com',
  );

  static const List<String> gmailScopes = [
    'email',
    'https://www.googleapis.com/auth/gmail.send',
  ];

  /// Conservative daily sending cap per Gmail account to avoid spam flags.
  static const int dailySenderLimit = 50;

  /// Default daily batch size for multi-day PDF campaigns.
  static const int defaultPdfDailyBatch = 40;

  /// Special token value used when authenticating in Simulation / Demo mode.
  static const String simulatedToken = 'SIMULATED_DEMO_TOKEN';

  static bool get isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static bool get supportsGoogleSignIn =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.macOS;
}
