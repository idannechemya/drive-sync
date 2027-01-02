import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'auth_service.dart';
import 'oauth_config.dart';

/// Google OAuth 2.0 implementation for Windows (and desktop) using the
/// official RFC 8252 Loopback IP + PKCE flow (`http://127.0.0.1:<port>`).
class DesktopOAuthService extends GoogleAuthService {
  DesktopOAuthService({
    String clientId = OAuthDefaults.desktopClientId,
    String clientSecret = OAuthDefaults.desktopClientSecret,
    FlutterSecureStorage? secureStorage,
    http.Client? httpClient,
  })  : _clientId = _sanitizeClientId(clientId),
        _clientSecret = clientSecret.trim(),
        _storage = secureStorage ?? const FlutterSecureStorage(),
        _http = httpClient ?? http.Client();

  static const _kAccessToken = 'drivesync_desktop_access_token';
  static const _kRefreshToken = 'drivesync_desktop_refresh_token';
  static const _kExpiryMs = 'drivesync_desktop_expiry_ms';
  static const _kUserEmail = 'drivesync_desktop_user_email';
  static const _kUserName = 'drivesync_desktop_user_name';
  static const _kUserPhoto = 'drivesync_desktop_user_photo';

  final FlutterSecureStorage _storage;
  final http.Client _http;

  String _clientId;
  String _clientSecret;

  AuthUser? _currentUser;
  String? _accessToken;
  String? _refreshToken;
  DateTime? _expiry;

  static String _sanitizeClientId(String raw) {
    var cleaned = raw.trim();
    if (cleaned.startsWith('https://')) {
      cleaned = cleaned.substring('https://'.length);
    } else if (cleaned.startsWith('http://')) {
      cleaned = cleaned.substring('http://'.length);
    }
    return cleaned.replaceAll('/', '').trim();
  }

  @override
  AuthUser? get currentUser => _currentUser;

  @override
  void updateCredentials({
    String? desktopClientId,
    String? desktopClientSecret,
    String? androidServerClientId,
  }) {
    if (desktopClientId != null) _clientId = _sanitizeClientId(desktopClientId);
    if (desktopClientSecret != null) _clientSecret = desktopClientSecret.trim();
  }

  @override
  Future<AuthUser?> restoreSession() async {
    try {
      final refresh = await _storage.read(key: _kRefreshToken);
      final access = await _storage.read(key: _kAccessToken);
      final expiryRaw = await _storage.read(key: _kExpiryMs);
      final email = await _storage.read(key: _kUserEmail);
      final name = await _storage.read(key: _kUserName);
      final photo = await _storage.read(key: _kUserPhoto);

      if (refresh == null || refresh.isEmpty || email == null || email.isEmpty) {
        return null;
      }

      _refreshToken = refresh;
      _accessToken = access;
      _expiry = expiryRaw != null
          ? DateTime.fromMillisecondsSinceEpoch(int.tryParse(expiryRaw) ?? 0)
          : null;
      _currentUser = AuthUser(
        email: email,
        displayName: name,
        photoUrl: photo,
      );
      return _currentUser;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<AuthUser> signIn() async {
    if (_clientId.isEmpty) {
      throw const AuthException(
        'OAuth Client ID is not configured. Open Settings and enter your '
        'Google Cloud Desktop OAuth Client ID and Client Secret.',
      );
    }

    final verifier = _generateCodeVerifier();
    final challenge = _generateCodeChallenge(verifier);
    final state = _generateRandomBase64Url(24);

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirectUri = 'http://127.0.0.1:${server.port}';

    try {
      final authUri = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
        'client_id': _clientId,
        'redirect_uri': redirectUri,
        'response_type': 'code',
        'scope': OAuthDefaults.desktopScopes.join(' '),
        'access_type': 'offline',
        'prompt': 'consent',
        'code_challenge': challenge,
        'code_challenge_method': 'S256',
        'state': state,
      });

      final launched = await launchUrl(
        authUri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        throw const AuthException(
          'Could not open the system browser for Google Sign-In.',
        );
      }

      final code = await _waitForAuthCode(server, expectedState: state);
      await _exchangeCodeForTokens(
        code: code,
        codeVerifier: verifier,
        redirectUri: redirectUri,
      );

      final user = await _fetchUserInfo(_accessToken!);
      _currentUser = user;
      await _persistSession();
      return user;
    } finally {
      await server.close(force: true);
    }
  }

  Future<String> _waitForAuthCode(
    HttpServer server, {
    required String expectedState,
  }) async {
    final completer = Completer<String>();
    final timeout = Timer(const Duration(minutes: 3), () {
      if (!completer.isCompleted) {
        completer.completeError(
          const AuthException('Google Sign-In timed out. Please try again.'),
        );
      }
    });

    late final StreamSubscription<HttpRequest> sub;
    sub = server.listen((HttpRequest request) async {
      final params = request.uri.queryParameters;
      final error = params['error'];
      final returnedState = params['state'];
      final code = params['code'];

      // Ignore favicon or unrelated browser requests.
      if (request.uri.path == '/favicon.ico') {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }

      if (error != null) {
        _writeHtmlResponse(
          request.response,
          title: 'Sign-In Cancelled',
          body: 'Google returned an error: $error. You can close this tab.',
          statusCode: HttpStatus.badRequest,
        );
        if (!completer.isCompleted) {
          completer.completeError(AuthException('Google Sign-In failed: $error'));
        }
        return;
      }

      if (code == null || returnedState != expectedState) {
        _writeHtmlResponse(
          request.response,
          title: 'Invalid OAuth Response',
          body: 'State mismatch or missing authorization code. Please retry.',
          statusCode: HttpStatus.badRequest,
        );
        if (!completer.isCompleted) {
          completer.completeError(
            const AuthException('Invalid OAuth callback state or missing code.'),
          );
        }
        return;
      }

      _writeHtmlResponse(
        request.response,
        title: 'DriveSync Signed In',
        body: 'Authentication succeeded! You can close this browser tab and '
            'return to DriveSync.',
      );
      if (!completer.isCompleted) {
        completer.complete(code);
      }
    });

    try {
      return await completer.future;
    } finally {
      timeout.cancel();
      await sub.cancel();
    }
  }

  void _writeHtmlResponse(
    HttpResponse response, {
    required String title,
    required String body,
    int statusCode = HttpStatus.ok,
  }) {
    response
      ..statusCode = statusCode
      ..headers.contentType = ContentType.html
      ..write('''
<!DOCTYPE html>
<html>
<head>
  <meta charset="utf-8" />
  <title>$title</title>
  <style>
    body { font-family: system-ui, -apple-system, sans-serif; display: flex;
           align-items: center; justify-content: center; height: 100vh;
           margin: 0; background: #0f172a; color: #f8fafc; }
    .card { background: #1e293b; padding: 32px 40px; border-radius: 16px;
            max-width: 440px; text-align: center; box-shadow: 0 20px 40px rgba(0,0,0,0.4); }
    h1 { margin: 0 0 12px; font-size: 22px; }
    p { margin: 0; color: #cbd5e1; line-height: 1.5; }
  </style>
</head>
<body>
  <div class="card">
    <h1>$title</h1>
    <p>$body</p>
  </div>
</body>
</html>
''');
    response.close();
  }

  Future<void> _exchangeCodeForTokens({
    required String code,
    required String codeVerifier,
    required String redirectUri,
  }) async {
    final body = <String, String>{
      'client_id': _clientId,
      'code': code,
      'code_verifier': codeVerifier,
      'grant_type': 'authorization_code',
      'redirect_uri': redirectUri,
    };
    if (_clientSecret.isNotEmpty) {
      body['client_secret'] = _clientSecret;
    }

    final response = await _http.post(
      Uri.https('oauth2.googleapis.com', '/token'),
      headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
      body: body,
    );

    final jsonMap = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode != 200) {
      final desc = jsonMap['error_description'] ?? jsonMap['error'] ?? response.body;
      throw AuthException('Token exchange failed: $desc');
    }

    final grantedScope = (jsonMap['scope'] as String?) ?? '';
    if (grantedScope.isNotEmpty &&
        !grantedScope.contains('https://www.googleapis.com/auth/drive')) {
      throw const AuthException(
        'Google Drive permission was not granted. Please tap Sign in again and '
        'check the box allowing access to your Google Drive files.',
      );
    }

    _accessToken = jsonMap['access_token'] as String?;
    final newRefresh = jsonMap['refresh_token'] as String?;
    if (newRefresh != null && newRefresh.isNotEmpty) {
      _refreshToken = newRefresh;
    }
    final expiresIn = (jsonMap['expires_in'] as num?)?.toInt() ?? 3600;
    _expiry = DateTime.now().add(Duration(seconds: expiresIn - 60));

    if (_accessToken == null || _accessToken!.isEmpty) {
      throw const AuthException('Google did not return an access token.');
    }
  }

  Future<AuthUser> _fetchUserInfo(String accessToken) async {
    final response = await _http.get(
      Uri.https('www.googleapis.com', '/oauth2/v3/userinfo'),
      headers: {'Authorization': 'Bearer $accessToken'},
    );
    if (response.statusCode != 200) {
      return const AuthUser(email: 'Google Account');
    }
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    return AuthUser(
      email: (data['email'] as String?) ?? 'Google Account',
      displayName: data['name'] as String?,
      photoUrl: data['picture'] as String?,
    );
  }

  @override
  Future<String> getAccessToken({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _accessToken != null &&
        _accessToken!.isNotEmpty &&
        _expiry != null &&
        DateTime.now().isBefore(_expiry!)) {
      return _accessToken!;
    }

    if (_refreshToken == null || _refreshToken!.isEmpty) {
      throw const AuthException('Not signed in. Please sign in with Google.');
    }
    if (_clientId.isEmpty) {
      throw const AuthException(
        'Desktop OAuth Client ID is missing. Check Settings.',
      );
    }

    final body = <String, String>{
      'client_id': _clientId,
      'refresh_token': _refreshToken!,
      'grant_type': 'refresh_token',
    };
    if (_clientSecret.isNotEmpty) {
      body['client_secret'] = _clientSecret;
    }

    final response = await _http.post(
      Uri.https('oauth2.googleapis.com', '/token'),
      headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
      body: body,
    );

    final jsonMap = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode != 200) {
      final desc = jsonMap['error_description'] ?? jsonMap['error'] ?? response.body;
      throw AuthException('Failed to refresh Google session: $desc. Please sign in again.');
    }

    _accessToken = jsonMap['access_token'] as String?;
    final expiresIn = (jsonMap['expires_in'] as num?)?.toInt() ?? 3600;
    _expiry = DateTime.now().add(Duration(seconds: expiresIn - 60));

    await _persistSession();
    return _accessToken!;
  }

  Future<void> _persistSession() async {
    if (_accessToken != null) {
      await _storage.write(key: _kAccessToken, value: _accessToken);
    }
    if (_refreshToken != null) {
      await _storage.write(key: _kRefreshToken, value: _refreshToken);
    }
    if (_expiry != null) {
      await _storage.write(
        key: _kExpiryMs,
        value: _expiry!.millisecondsSinceEpoch.toString(),
      );
    }
    if (_currentUser != null) {
      await _storage.write(key: _kUserEmail, value: _currentUser!.email);
      if (_currentUser!.displayName != null) {
        await _storage.write(key: _kUserName, value: _currentUser!.displayName);
      }
      if (_currentUser!.photoUrl != null) {
        await _storage.write(key: _kUserPhoto, value: _currentUser!.photoUrl);
      }
    }
  }

  @override
  Future<void> signOut() async {
    final tokenToRevoke = _refreshToken ?? _accessToken;
    if (tokenToRevoke != null && tokenToRevoke.isNotEmpty) {
      try {
        await _http.post(
          Uri.https('oauth2.googleapis.com', '/revoke'),
          headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
          body: {'token': tokenToRevoke},
        );
      } catch (_) {
        // Best-effort revocation.
      }
    }

    _currentUser = null;
    _accessToken = null;
    _refreshToken = null;
    _expiry = null;

    await Future.wait([
      _storage.delete(key: _kAccessToken),
      _storage.delete(key: _kRefreshToken),
      _storage.delete(key: _kExpiryMs),
      _storage.delete(key: _kUserEmail),
      _storage.delete(key: _kUserName),
      _storage.delete(key: _kUserPhoto),
    ]);
  }

  String _generateCodeVerifier() => _generateRandomBase64Url(64);

  String _generateCodeChallenge(String verifier) {
    final digest = sha256.convert(utf8.encode(verifier));
    return base64UrlEncode(digest.bytes).replaceAll('=', '');
  }

  String _generateRandomBase64Url(int byteLength) {
    final rng = Random.secure();
    final bytes = List<int>.generate(byteLength, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }
}
