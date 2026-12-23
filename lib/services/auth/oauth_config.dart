/// Compile-time OAuth defaults (can be overridden at runtime in Settings).
class OAuthDefaults {
  const OAuthDefaults._();

  static const String desktopClientId = String.fromEnvironment(
    'GOOGLE_DESKTOP_CLIENT_ID',
    defaultValue: '',
  );

  static const String desktopClientSecret = String.fromEnvironment(
    'GOOGLE_DESKTOP_CLIENT_SECRET',
    defaultValue: '',
  );

  static const String androidServerClientId = String.fromEnvironment(
    'GOOGLE_ANDROID_SERVER_CLIENT_ID',
    defaultValue: '',
  );

  /// Full Google Drive scope required to browse, create, update, and delete
  /// files inside any user-chosen visible folder in My Drive.
  static const List<String> driveScopes = <String>[
    'https://www.googleapis.com/auth/drive',
  ];

  static const List<String> desktopScopes = <String>[
    'https://www.googleapis.com/auth/drive',
    'openid',
    'email',
    'profile',
  ];
}
