import 'package:google_sign_in/google_sign_in.dart';

import 'auth_service.dart';
import 'oauth_config.dart';

/// Native Android Google Sign-In backed by `google_sign_in` 7.x.
class AndroidOAuthService extends GoogleAuthService {
  AndroidOAuthService({
    String serverClientId = OAuthDefaults.androidServerClientId,
  }) : _serverClientId = serverClientId.trim();

  String _serverClientId;
  bool _initialized = false;
  GoogleSignInAccount? _account;
  String? _cachedAccessToken;

  @override
  AuthUser? get currentUser {
    final account = _account;
    if (account == null) return null;
    return AuthUser(
      email: account.email,
      displayName: account.displayName,
      photoUrl: account.photoUrl,
    );
  }

  @override
  void updateCredentials({
    String? desktopClientId,
    String? desktopClientSecret,
    String? androidServerClientId,
  }) {
    if (androidServerClientId != null) {
      _serverClientId = androidServerClientId.trim();
    }
  }

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    await GoogleSignIn.instance.initialize(
      serverClientId: _serverClientId.isEmpty ? null : _serverClientId,
    );
    _initialized = true;
  }

  @override
  Future<AuthUser?> restoreSession() async {
    try {
      await _ensureInitialized();
      final future = GoogleSignIn.instance.attemptLightweightAuthentication();
      if (future == null) return null;
      final account = await future;
      if (account == null) return null;

      final authz = await account.authorizationClient.authorizationForScopes(
        OAuthDefaults.driveScopes,
      );
      if (authz == null) {
        return null;
      }

      _account = account;
      _cachedAccessToken = authz.accessToken;
      return currentUser;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<AuthUser> signIn() async {
    try {
      await _ensureInitialized();
      final account = await GoogleSignIn.instance.authenticate(
        scopeHint: OAuthDefaults.driveScopes,
      );

      final authz =
          await account.authorizationClient.authorizationForScopes(
            OAuthDefaults.driveScopes,
          ) ??
          await account.authorizationClient.authorizeScopes(
            OAuthDefaults.driveScopes,
          );

      _account = account;
      _cachedAccessToken = authz.accessToken;
      return currentUser!;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        throw const AuthException('Google Sign-In was cancelled.');
      }
      throw AuthException(
        'Google Sign-In failed (${e.code.name}): ${e.description ?? 'Check Android OAuth Client ID & SHA-1 configuration.'}',
      );
    } catch (e) {
      throw AuthException('Google Sign-In failed: $e');
    }
  }

  @override
  Future<String> getAccessToken({bool forceRefresh = false}) async {
    final account = _account;
    if (account == null) {
      throw const AuthException('Not signed in. Please sign in with Google.');
    }

    if (forceRefresh && _cachedAccessToken != null) {
      await account.authorizationClient.clearAuthorizationToken(
        accessToken: _cachedAccessToken!,
      );
      _cachedAccessToken = null;
    }

    final authz =
        await account.authorizationClient.authorizationForScopes(
          OAuthDefaults.driveScopes,
        ) ??
        await account.authorizationClient.authorizeScopes(
          OAuthDefaults.driveScopes,
        );

    _cachedAccessToken = authz.accessToken;
    return authz.accessToken;
  }

  @override
  Future<void> signOut() async {
    try {
      await _ensureInitialized();
      await GoogleSignIn.instance.signOut();
    } finally {
      _account = null;
      _cachedAccessToken = null;
    }
  }
}
