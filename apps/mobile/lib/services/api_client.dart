import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../models/api_models.dart';
import 'local_queue.dart';
import 'sms_parser.dart';

export '../models/api_models.dart';

/// Authenticated user profile returned by `/api/auth/*`.
class AuthUser {
  const AuthUser({
    required this.id,
    required this.email,
    required this.name,
    this.currency = 'INR',
    this.monthlyBudget = 0.0,
  });

  final String id;
  final String email;
  final String name;
  final String currency;
  final double monthlyBudget;

  factory AuthUser.fromJson(Map<String, dynamic> json) {
    return AuthUser(
      id: (json['id'] ?? json['_id'] ?? '') as String,
      email: (json['email'] ?? '') as String,
      name: (json['name'] ?? '') as String,
      currency: (json['currency'] as String?) ?? 'INR',
      monthlyBudget: (json['monthlyBudget'] as num?)?.toDouble() ?? 0.0,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'email': email,
        'name': name,
        'currency': currency,
        'monthlyBudget': monthlyBudget,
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
    String baseUrl = const String.fromEnvironment(
      'API_BASE_URL',
      defaultValue: 'http://10.0.2.2:4000',
    ),
    http.Client? httpClient,
    TokenStorage? tokenStorage,
  })  : _baseUrl = _normalizeBaseUrl(baseUrl),
        _http = httpClient ?? http.Client(),
        _storage = tokenStorage ?? SecureTokenStorage();

  String _baseUrl;
  String get baseUrl => _baseUrl;
  final http.Client _http;
  final TokenStorage _storage;

  static const _accessTokenKey = 'smart_track_access_token';
  static const _refreshTokenKey = 'smart_track_refresh_token';
  static const _userKey = 'smart_track_user';
  static const _serverUrlKey = 'smart_track_server_url';

  static String _normalizeBaseUrl(String raw) {
    return raw.trim().replaceAll(RegExp(r'/+$'), '');
  }

  /// Loads persisted runtime Server URL (if configured by the user).
  Future<void> initServerUrl() async {
    final saved = await _storage.read(_serverUrlKey);
    if (saved != null && saved.trim().isNotEmpty) {
      _baseUrl = _normalizeBaseUrl(saved);
    }
  }

  /// Validates, persists, and applies a new runtime Server URL.
  Future<void> setServerUrl(String url) async {
    final normalized = _normalizeBaseUrl(url);
    final uri = Uri.tryParse(normalized);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw const ApiException(
        'Enter a valid URL starting with http:// or https://',
      );
    }
    _baseUrl = normalized;
    await _storage.write(_serverUrlKey, normalized);
  }

  /// Pings `GET /health` on [candidateUrl] (or current [baseUrl]) to verify reachability.
  Future<bool> checkHealth([String? candidateUrl]) async {
    final target = candidateUrl != null
        ? _normalizeBaseUrl(candidateUrl)
        : _baseUrl;
    try {
      final res = await _http
          .get(Uri.parse('$target/health'))
          .timeout(const Duration(seconds: 5));
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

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
    final savedServerUrl = await _storage.read(_serverUrlKey);
    await _storage.deleteAll();
    if (savedServerUrl != null && savedServerUrl.isNotEmpty) {
      await _storage.write(_serverUrlKey, savedServerUrl);
    }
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
    final txList = body['transactions'] as List<dynamic>?;
    final syncedKeys = syncedRaw != null
        ? syncedRaw.map((e) => e.toString()).toList()
        : txList != null
            ? txList
                .whereType<Map<String, dynamic>>()
                .map((e) => (e['dedupeKey'] ?? '').toString())
                .where((e) => e.isNotEmpty)
                .toList()
            : payload.map((e) => e['dedupeKey'] as String).toList();

    final insertedCount = (body['syncedCount'] as num?)?.toInt() ??
        (body['insertedCount'] as num?)?.toInt() ??
        syncedKeys.length;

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
    final allKeys = <String>[];
    var totalInserted = 0;
    const chunkSize = 100;
    for (var i = 0; i < parsed.length; i += chunkSize) {
      final end = (i + chunkSize < parsed.length) ? i + chunkSize : parsed.length;
      final chunk = parsed.sublist(i, end);
      final result = await syncTransactions(chunk);
      allKeys.addAll(result.syncedDedupeKeys);
      totalInserted += result.insertedCount;
      await queue.markSynced(chunk.map((row) => row.dedupeKey).toList());
    }
    return SyncResult(
      syncedDedupeKeys: allKeys,
      insertedCount: totalInserted,
    );
  }

  /// Fetches monthly spend, category breakdown, and forecast pace from `GET /api/analytics/overview`.
  Future<OverviewData> fetchOverview({String? month}) async {
    final query = (month != null && month.isNotEmpty)
        ? '?month=${Uri.encodeQueryComponent(month)}'
        : '';
    final body = await _authorizedJson(
      'GET',
      '/api/analytics/overview$query',
      fallbackError: 'Failed to load overview',
    );
    return OverviewData.fromJson(body);
  }

  /// Fetches multi-month trends, weekly breakdown, and heatmap from `GET /api/analytics/trends`.
  Future<AnalyticsTrendsData> fetchAnalyticsTrends({
    String? month,
    int months = 6,
  }) async {
    final params = <String>['months=$months'];
    if (month != null && month.isNotEmpty) {
      params.add('month=${Uri.encodeQueryComponent(month)}');
    }
    final body = await _authorizedJson(
      'GET',
      '/api/analytics/trends?${params.join('&')}',
      fallbackError: 'Failed to load analytics trends',
    );
    return AnalyticsTrendsData.fromJson(body);
  }

  /// Fetches transactions from `GET /api/transactions`.
  Future<TransactionsPage> fetchTransactions({
    String? status,
    String? category,
    String? q,
    int limit = 50,
  }) async {
    final params = <String, String>{'limit': limit.toString()};
    if (status != null && status.isNotEmpty) params['status'] = status;
    if (category != null && category.isNotEmpty) params['category'] = category;
    if (q != null && q.trim().isNotEmpty) params['q'] = q.trim();
    final query = Uri(queryParameters: params).query;
    final body = await _authorizedJson(
      'GET',
      '/api/transactions?$query',
      fallbackError: 'Failed to load transactions',
    );
    final rawList = body['transactions'];
    final items = rawList is List
        ? rawList
            .whereType<Map<String, dynamic>>()
            .map(TransactionItem.fromJson)
            .toList()
        : const <TransactionItem>[];
    final needsContextCount =
        (body['needsContextCount'] as num?)?.toInt() ?? 0;
    return TransactionsPage(
      transactions: items,
      needsContextCount: needsContextCount,
    );
  }

  /// Creates a manual transaction via `POST /api/transactions`.
  Future<TransactionItem> createTransaction({
    required String direction,
    required double amount,
    required String merchantRaw,
    String? category,
    String? note,
    List<String>? tags,
    String? accountId,
  }) async {
    final payload = <String, dynamic>{
      'direction': direction,
      'amount': amount,
      'merchantRaw': merchantRaw.trim(),
    };
    if (category != null && category.isNotEmpty) payload['category'] = category;
    if (note != null && note.trim().isNotEmpty) payload['note'] = note.trim();
    if (tags != null && tags.isNotEmpty) payload['tags'] = tags;
    if (accountId != null && accountId.isNotEmpty) {
      payload['accountId'] = accountId;
    }

    final body = await _authorizedJson(
      'POST',
      '/api/transactions',
      payload: payload,
      fallbackError: 'Failed to create transaction',
    );
    final txJson = body['transaction'];
    if (txJson is! Map<String, dynamic>) {
      throw const ApiException('Malformed transaction response');
    }
    return TransactionItem.fromJson(txJson);
  }

  /// Updates any transaction fields via `PATCH /api/transactions/:id`.
  Future<TransactionItem> updateTransaction(
    String id, {
    String? direction,
    double? amount,
    String? merchantRaw,
    String? category,
    DateTime? occurredAt,
    String? note,
    List<String>? tags,
  }) async {
    final payload = <String, dynamic>{};
    if (direction != null) payload['direction'] = direction;
    if (amount != null) payload['amount'] = amount;
    if (merchantRaw != null) payload['merchantRaw'] = merchantRaw;
    if (category != null) payload['category'] = category;
    if (occurredAt != null) {
      payload['occurredAt'] = occurredAt.toUtc().toIso8601String();
    }
    if (note != null) payload['note'] = note;
    if (tags != null) payload['tags'] = tags;

    final body = await _authorizedJson(
      'PATCH',
      '/api/transactions/${Uri.encodeComponent(id)}',
      payload: payload,
      fallbackError: 'Failed to update transaction',
    );
    final txJson = body['transaction'];
    if (txJson is! Map<String, dynamic>) {
      throw const ApiException('Malformed transaction response');
    }
    return TransactionItem.fromJson(txJson);
  }

  /// Deletes a transaction via `DELETE /api/transactions/:id`.
  Future<void> deleteTransaction(String id) async {
    await _authorizedJson(
      'DELETE',
      '/api/transactions/${Uri.encodeComponent(id)}',
      fallbackError: 'Failed to delete transaction',
    );
  }

  /// Deletes an account via `DELETE /api/accounts/:id`.
  Future<void> deleteAccount(String id) async {
    await _authorizedJson(
      'DELETE',
      '/api/accounts/${Uri.encodeComponent(id)}',
      fallbackError: 'Failed to delete account',
    );
  }

  /// Updates monthly budget via `PATCH /api/auth/me`.
  Future<AuthUser> updateMonthlyBudget(double monthlyBudget) async {
    final body = await _authorizedJson(
      'PATCH',
      '/api/auth/me',
      payload: {'monthlyBudget': monthlyBudget},
      fallbackError: 'Failed to update budget',
    );
    final userJson = body['user'];
    if (userJson is! Map<String, dynamic>) {
      throw const ApiException('Malformed user response');
    }
    final user = AuthUser.fromJson(userJson);
    await _storage.write(_userKey, jsonEncode(user.toJson()));
    return user;
  }

  /// Updates user context (note, tags, category) via `PATCH /api/transactions/:id/context`.
  Future<TransactionItem> updateTransactionContext(
    String id, {
    String? note,
    List<String>? tags,
    String? category,
  }) async {
    final payload = <String, dynamic>{};
    if (note != null) payload['note'] = note;
    if (tags != null) payload['tags'] = tags;
    if (category != null && category.isNotEmpty) payload['category'] = category;

    final body = await _authorizedJson(
      'PATCH',
      '/api/transactions/${Uri.encodeComponent(id)}/context',
      payload: payload,
      fallbackError: 'Failed to update transaction context',
    );
    final txJson = body['transaction'];
    if (txJson is! Map<String, dynamic>) {
      throw const ApiException('Malformed transaction response');
    }
    return TransactionItem.fromJson(txJson);
  }

  /// Fetches detected bank accounts from `GET /api/accounts`.
  Future<List<AccountItem>> fetchAccounts() async {
    final body = await _authorizedJson(
      'GET',
      '/api/accounts',
      fallbackError: 'Failed to load accounts',
    );
    final raw = body['accounts'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(AccountItem.fromJson)
        .toList();
  }

  /// Creates a bank account via `POST /api/accounts`.
  Future<AccountItem> createAccount({
    required String bankName,
    required String accountLast4,
    double manualBalance = 0,
  }) async {
    final body = await _authorizedJson(
      'POST',
      '/api/accounts',
      payload: {
        'bankName': bankName.trim(),
        'accountLast4': accountLast4.trim(),
        'manualBalance': manualBalance,
      },
      fallbackError: 'Failed to create account',
    );
    final accJson = body['account'];
    if (accJson is! Map<String, dynamic>) {
      throw const ApiException('Malformed account response');
    }
    return AccountItem.fromJson(accJson);
  }

  /// Updates manual balance for an account via `PATCH /api/accounts/:id/balance`.
  Future<AccountItem> updateAccountBalance(
    String id,
    double manualBalance,
  ) async {
    final body = await _authorizedJson(
      'PATCH',
      '/api/accounts/${Uri.encodeComponent(id)}/balance',
      payload: {'manualBalance': manualBalance},
      fallbackError: 'Failed to update account balance',
    );
    final accJson = body['account'];
    if (accJson is! Map<String, dynamic>) {
      throw const ApiException('Malformed account response');
    }
    return AccountItem.fromJson(accJson);
  }

  /// Fetches flagged anomaly transactions from `GET /api/analytics/anomalies`.
  Future<List<TransactionItem>> fetchAnomalies() async {
    final body = await _authorizedJson(
      'GET',
      '/api/analytics/anomalies',
      fallbackError: 'Failed to load anomalies',
    );
    final raw = body['anomalies'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(TransactionItem.fromJson)
        .toList();
  }

  /// Fetches detected recurring subscriptions from `GET /api/subscriptions`.
  Future<List<SubscriptionItem>> fetchSubscriptions() async {
    final body = await _authorizedJson(
      'GET',
      '/api/subscriptions',
      fallbackError: 'Failed to load subscriptions',
    );
    final raw = body['subscriptions'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(SubscriptionItem.fromJson)
        .toList();
  }

  /// Submits a natural-language question to `POST /api/insights/ask`.
  Future<AskInsightResult> askInsight(String question) async {
    final body = await _authorizedJson(
      'POST',
      '/api/insights/ask',
      payload: {'question': question.trim()},
      fallbackError: 'Failed to ask insight',
    );
    final insightJson = body['insight'] is Map<String, dynamic>
        ? body['insight'] as Map<String, dynamic>
        : <String, dynamic>{
            'title': question,
            'narrative': body['answer'] ?? '',
            'citedTransactionIds': body['citedTransactionIds'] ?? const [],
          };
    final insight = InsightItem.fromJson(insightJson);
    final rawCited = body['citedTransactionIds'];
    final cited = rawCited is List
        ? rawCited.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : insight.citedTransactionIds;
    final answer = (body['answer'] as String?)?.trim().isNotEmpty == true
        ? (body['answer'] as String).trim()
        : insight.narrative;
    final modelName = (body['modelName'] as String?) ?? insight.modelName;
    final provider = (body['provider'] as String?) ?? insight.provider;
    return AskInsightResult(
      insight: insight,
      answer: answer,
      citedTransactionIds: cited,
      modelName: modelName,
      provider: provider,
    );
  }

  /// Fetches saved explainable insights from `GET /api/insights`.
  Future<List<InsightItem>> fetchInsights() async {
    final body = await _authorizedJson(
      'GET',
      '/api/insights',
      fallbackError: 'Failed to load insights',
    );
    final raw = body['insights'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(InsightItem.fromJson)
        .toList();
  }

  Future<Map<String, dynamic>> _authorizedJson(
    String method,
    String path, {
    Map<String, dynamic>? payload,
    required String fallbackError,
  }) async {
    var res = await _sendAuthorized(method, path, payload: payload);
    if (res.statusCode == 401) {
      final refreshed = await refresh();
      if (refreshed) {
        res = await _sendAuthorized(method, path, payload: payload);
      }
    }

    final body = _decodeJson(res);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException(
        (body['error'] ?? body['message'] ?? fallbackError) as String,
        statusCode: res.statusCode,
      );
    }
    return body;
  }

  Future<http.Response> _sendAuthorized(
    String method,
    String path, {
    Map<String, dynamic>? payload,
  }) async {
    final token = await getAccessToken();
    if (token == null || token.isEmpty) {
      throw const ApiException('Not authenticated', statusCode: 401);
    }

    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
    };
    final uri = _uri(path);
    final encoded = payload != null ? jsonEncode(payload) : null;

    switch (method) {
      case 'GET':
        return _http.get(uri, headers: headers);
      case 'POST':
        return _http.post(uri, headers: headers, body: encoded);
      case 'PATCH':
        return _http.patch(uri, headers: headers, body: encoded);
      case 'DELETE':
        return _http.delete(uri, headers: headers);
      default:
        throw ArgumentError('Unsupported HTTP method: $method');
    }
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
