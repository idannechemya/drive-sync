import 'auth_service.dart';
import 'desktop_oauth_service.dart';

/// Creates the unified Browser OAuth 2.0 + PKCE + Refresh Token service used
/// across both Windows and Android (including GrapheneOS without Google Play
/// Services or SHA-1 dependencies, and compatible with background WorkManager).
GoogleAuthService createPlatformAuthService({
  String desktopClientId = '',
  String desktopClientSecret = '',
  String androidServerClientId = '',
}) {
  return DesktopOAuthService(
    clientId: desktopClientId,
    clientSecret: desktopClientSecret,
  );
}
