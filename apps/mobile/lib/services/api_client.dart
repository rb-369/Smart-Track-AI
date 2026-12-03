import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'local_queue.dart';
import 'sms_parser.dart';

/// Authenticated user profile returned by `/api/auth/*`.
class AuthUser {
  const AuthUser({
    required this.id,
    required this.email,
    required this.name,
    this.currency = 'INR',
  });

  final String id;
  final String email;
  final String name;
  final String currency;

  factory AuthUser.fromJson(Map<String, dynamic> json) {
    return AuthUser(
      id: (json['id'] ?? json['_id'] ?? '') as String,
      email: (json['email'] ?? '') as String,
      name: (json['name'] ?? '') as String,
      currency: (json['currency'] as String?) ?? 'INR',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'email': email,
        'name': name,
        'currency': currency,
      };
}

/// Exception thrown by [ApiClient] on HTTP or network errors.
class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'ApiException($statusCode): $message';
}

/// Abstraction over secure key-value storage for JWT tokens.
abstract class TokenStorage {
  Future<void> write(String key, String value);
  Future<String?> read(String key);
  Future<void> deleteAll();
}

class SecureTokenStorage implements TokenStorage {
  SecureTokenStorage([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> deleteAll() => _storage.deleteAll();
}

/// Result of syncing a batch of transactions to `POST /api/transactions/sync`.
class SyncResult {
  const SyncResult({
    required this.syncedDedupeKeys,
    required this.insertedCount,
  });

  final List<String> syncedDedupeKeys;
  final int insertedCount;
}

/// HTTP client for Smart-Track-AI Node.js API (`/api/auth/*`, `/api/transactions/sync`).
class ApiClient {
  ApiClient({
    this.baseUrl = 'http://10.0.2.2:4000',
    http.Client? httpClient,
    TokenStorage? tokenStorage,
  })  : _http = httpClient ?? http.Client(),
        _storage = tokenStorage ?? SecureTokenStorage();

  final String baseUrl;
  final http.Client _http;
  final TokenStorage _storage;

  static const _accessTokenKey = 'smart_track_access_token';
  static const _refreshTokenKey = 'smart_track_refresh_token';
  static const _userKey = 'smart_track_user';

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  Future<String?> getAccessToken() => _storage.read(_accessTokenKey);
  Future<String?> getRefreshToken() => _storage.read(_refreshTokenKey);

  Future<AuthUser?> getStoredUser() async {
    final raw = await _storage.read(_userKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      return AuthUser.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<bool> hasSession() async {
    final token = await getAccessToken();
    return token != null && token.isNotEmpty;
  }

  Future<AuthUser> register({
    required String name,
    required String email,
    required String password,
  }) async {
    final res = await _http.post(
      _uri('/api/auth/register'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'name': name.trim(),
        'email': email.trim().toLowerCase(),
        'password': password,
      }),
    );

    final body = _decodeJson(res);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException(
        (body['error'] ?? body['message'] ?? 'Registration failed') as String,
        statusCode: res.statusCode,
      );
    }

    return _persistAuthResponse(body);
  }

  Future<AuthUser> login({
    required String email,
    required String password,
  }) async {
    final res = await _http.post(
      _uri('/api/auth/login'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'email': email.trim().toLowerCase(),
        'password': password,
      }),
    );

    final body = _decodeJson(res);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException(
        (body['error'] ?? body['message'] ?? 'Invalid credentials') as String,
        statusCode: res.statusCode,
      );
    }

    return _persistAuthResponse(body);
  }

  Future<bool> refresh() async {
    final refreshToken = await getRefreshToken();
    if (refreshToken == null || refreshToken.isEmpty) return false;

    final res = await _http.post(
      _uri('/api/auth/refresh'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'refreshToken': refreshToken}),
    );

    if (res.statusCode < 200 || res.statusCode >= 300) {
      return false;
    }

    final body = _decodeJson(res);
    final newAccess = body['accessToken'] as String?;
    final newRefresh = body['refreshToken'] as String?;
    if (newAccess != null && newAccess.isNotEmpty) {
      await _storage.write(_accessTokenKey, newAccess);
    }
    if (newRefresh != null && newRefresh.isNotEmpty) {
      await _storage.write(_refreshTokenKey, newRefresh);
    }
    return newAccess != null && newAccess.isNotEmpty;
  }

  Future<void> logout() async {
    final refreshToken = await getRefreshToken();
    final accessToken = await getAccessToken();
    if (refreshToken != null && accessToken != null) {
      try {
        await _http.post(
          _uri('/api/auth/logout'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $accessToken',
          },
          body: jsonEncode({'refreshToken': refreshToken}),
        );
      } catch (_) {
        // Always clear local session even if server is unreachable.
      }
    }
    await _storage.deleteAll();
  }

  /// Syncs [transactions] to `POST /api/transactions/sync` idempotently.
  Future<SyncResult> syncTransactions(
    List<ParsedSmsTransaction> transactions,
  ) async {
    if (transactions.isEmpty) {
      return const SyncResult(syncedDedupeKeys: [], insertedCount: 0);
    }

    final user = await getStoredUser();
    final userId = user?.id ?? '';
    final payload = transactions
        .map((tx) => tx.toSyncJson(userId: userId.isNotEmpty ? userId : null))
        .toList();

    var res = await _sendSyncRequest(payload);
    if (res.statusCode == 401) {
      final refreshed = await refresh();
      if (refreshed) {
        res = await _sendSyncRequest(payload);
      }
    }

    final body = _decodeJson(res);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException(
        (body['error'] ?? body['message'] ?? 'Sync failed') as String,
        statusCode: res.statusCode,
      );
    }

    final syncedRaw = body['syncedDedupeKeys'] as List<dynamic>?;
    final syncedKeys = syncedRaw != null
        ? syncedRaw.map((e) => e.toString()).toList()
        : payload.map((e) => e['dedupeKey'] as String).toList();

    final insertedCount =
        (body['insertedCount'] as num?)?.toInt() ?? syncedKeys.length;

    return SyncResult(
      syncedDedupeKeys: syncedKeys,
      insertedCount: insertedCount,
    );
  }

  /// Reads pending transactions from [queue], syncs them, and marks synced rows.
  Future<SyncResult> syncPendingQueue(LocalQueueService queue) async {
    final pending = await queue.getPending();
    if (pending.isEmpty) {
      return const SyncResult(syncedDedupeKeys: [], insertedCount: 0);
    }

    final parsed = pending.map((row) => row.toParsedTransaction()).toList();
    final result = await syncTransactions(parsed);
    await queue.markSynced(pending.map((row) => row.dedupeKey).toList());
    return result;
  }

  Future<http.Response> _sendSyncRequest(
    List<Map<String, dynamic>> transactionsPayload,
  ) async {
    final token = await getAccessToken();
    if (token == null || token.isEmpty) {
      throw const ApiException('Not authenticated', statusCode: 401);
    }

    return _http.post(
      _uri('/api/transactions/sync'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode({'transactions': transactionsPayload}),
    );
  }

  Future<AuthUser> _persistAuthResponse(Map<String, dynamic> body) async {
    final accessToken = body['accessToken'] as String?;
    final refreshToken = body['refreshToken'] as String?;
    final userJson = body['user'] as Map<String, dynamic>?;

    if (accessToken == null || userJson == null) {
      throw const ApiException('Malformed authentication response');
    }

    final user = AuthUser.fromJson(userJson);
    await _storage.write(_accessTokenKey, accessToken);
    if (refreshToken != null) {
      await _storage.write(_refreshTokenKey, refreshToken);
    }
    await _storage.write(_userKey, jsonEncode(user.toJson()));
    return user;
  }

  Map<String, dynamic> _decodeJson(http.Response res) {
    if (res.body.isEmpty) return {};
    try {
      final decoded = jsonDecode(res.body);
      return decoded is Map<String, dynamic> ? decoded : {};
    } catch (_) {
      return {};
    }
  }
}
