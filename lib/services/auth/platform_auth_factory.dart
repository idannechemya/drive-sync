import 'dart:io';

import 'android_oauth_service.dart';
import 'auth_service.dart';
import 'desktop_oauth_service.dart';

/// Creates the right [GoogleAuthService] for the current host platform.
GoogleAuthService createPlatformAuthService({
  String desktopClientId = '',
  String desktopClientSecret = '',
  String androidServerClientId = '',
}) {
  if (Platform.isAndroid) {
    return AndroidOAuthService(serverClientId: androidServerClientId);
  }
  return DesktopOAuthService(
    clientId: desktopClientId,
    clientSecret: desktopClientSecret,
  );
}
