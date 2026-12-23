import 'package:http/http.dart' as http;

class AuthUser {
  const AuthUser({
    required this.email,
    this.displayName,
    this.photoUrl,
  });

  final String email;
  final String? displayName;
  final String? photoUrl;
}

class AuthException implements Exception {
  const AuthException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Platform-agnostic interface for Google authentication & authorized HTTP.
abstract class GoogleAuthService {
  AuthUser? get currentUser;

  bool get isSignedIn => currentUser != null;

  /// Attempts to silently restore a previously saved session without UI.
  Future<AuthUser?> restoreSession();

  /// Triggers an interactive Google Sign-In flow with Google Drive permissions.
  Future<AuthUser> signIn();

  /// Signs out and clears cached credentials.
  Future<void> signOut();

  /// Returns a valid Bearer access token (refreshing if expired).
  Future<String> getAccessToken({bool forceRefresh = false});

  /// Creates an [http.Client] that attaches Bearer auth headers and retries
  /// once on HTTP 401 with a refreshed token.
  http.Client createAuthenticatedClient() =>
      AuthenticatedHttpClient(getAccessToken: getAccessToken);

  /// Updates runtime OAuth client credentials (used on Windows desktop and
  /// optional Android serverClientId).
  void updateCredentials({
    String? desktopClientId,
    String? desktopClientSecret,
    String? androidServerClientId,
  });
}

/// HTTP client wrapper that injects fresh Google OAuth Bearer headers.
class AuthenticatedHttpClient extends http.BaseClient {
  AuthenticatedHttpClient({
    required this.getAccessToken,
    http.Client? inner,
  }) : _inner = inner ?? http.Client();

  final Future<String> Function({bool forceRefresh}) getAccessToken;
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final token = await getAccessToken(forceRefresh: false);
    request.headers['Authorization'] = 'Bearer $token';

    final response = await _inner.send(request);
    if (response.statusCode == 401 && request is http.Request) {
      // Drain original response before retrying once with a refreshed token.
      await response.stream.drain<void>();
      final refreshed = await getAccessToken(forceRefresh: true);
      final retry = http.Request(request.method, request.url)
        ..headers.addAll(request.headers)
        ..headers['Authorization'] = 'Bearer $refreshed'
        ..bodyBytes = request.bodyBytes;
      return _inner.send(retry);
    }
    return response;
  }

  @override
  void close() {
    _inner.close();
  }
}
