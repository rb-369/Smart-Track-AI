import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_track_mobile/services/api_client.dart';

class _InMemoryTokenStorage implements TokenStorage {
  final Map<String, String> _store = {};

  @override
  Future<void> deleteAll() async => _store.clear();

  @override
  Future<String?> read(String key) async => _store[key];

  @override
  Future<void> write(String key, String value) async => _store[key] = value;
}

Future<ApiClient> _createAuthedClient(MockClient mockHttp) async {
  final storage = _InMemoryTokenStorage();
  await storage.write('smart_track_access_token', 'access-123');
  await storage.write('smart_track_refresh_token', 'refresh-123');
  return ApiClient(
    baseUrl: 'http://localhost:4000',
    httpClient: mockHttp,
    tokenStorage: storage,
  );
}

void main() {
  test('ApiClient fetchOverview, fetchAccounts, and updateAccountBalance',
      () async {
    final mockHttp = MockClient((req) async {
      if (req.method == 'GET' && req.url.path == '/api/analytics/overview') {
        return http.Response(
          jsonEncode({
            'month': '2026-12',
            'totalSpend': 4500.0,
            'totalCredit': 10000.0,
            'needsContextCount': 2,
            'categoryBreakdown': [
              {'category': 'Food & Dining', 'amount': 2500.0, 'count': 4},
            ],
            'forecast': {
              'projectedSpend': 9000.0,
              'currentSpend': 4500.0,
              'daysElapsed': 15,
              'daysInMonth': 31,
              'method': 'run_rate_fallback',
            },
          }),
          200,
        );
      }
      if (req.method == 'GET' && req.url.path == '/api/accounts') {
        return http.Response(
          jsonEncode({
            'accounts': [
              {
                'id': 'acc1',
                'bankName': 'IOB',
                'accountLast4': '52',
                'manualBalance': 12000.0,
              },
            ],
          }),
          200,
        );
      }
      if (req.method == 'PATCH' &&
          req.url.path == '/api/accounts/acc1/balance') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'account': {
              'id': 'acc1',
              'bankName': 'IOB',
              'accountLast4': '52',
              'manualBalance': body['manualBalance'],
            },
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final client = await _createAuthedClient(mockHttp);
    final overview = await client.fetchOverview(month: '2026-12');
    expect(overview.month, '2026-12');
    expect(overview.totalSpend, 4500.0);
    expect(overview.needsContextCount, 2);
    expect(overview.categoryBreakdown.first.category, 'Food & Dining');

    final accounts = await client.fetchAccounts();
    expect(accounts.length, 1);
    expect(accounts.first.shortLabel, 'IOB •52');

    final updated = await client.updateAccountBalance('acc1', 15250.5);
    expect(updated.manualBalance, 15250.5);
  });

  test('ApiClient fetchTransactions & updateTransactionContext', () async {
    final mockHttp = MockClient((req) async {
      if (req.method == 'GET' && req.url.path == '/api/transactions') {
        expect(req.url.queryParameters['status'], 'needs_context');
        return http.Response(
          jsonEncode({
            'needsContextCount': 1,
            'transactions': [
              {
                'id': 'tx1',
                'direction': 'debit',
                'amount': 240.0,
                'merchantRaw': 'SWIGGY',
                'merchantNormalized': 'Swiggy',
                'dedupeKey': 'dk1',
                'occurredAt': '2026-12-03T10:00:00Z',
                'category': 'Food & Dining',
                'status': 'needs_context',
                'userContext': {'note': '', 'tags': []},
              },
            ],
          }),
          200,
        );
      }
      if (req.method == 'PATCH' &&
          req.url.path == '/api/transactions/tx1/context') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'transaction': {
              'id': 'tx1',
              'direction': 'debit',
              'amount': 240.0,
              'merchantRaw': 'SWIGGY',
              'merchantNormalized': 'Swiggy',
              'dedupeKey': 'dk1',
              'occurredAt': '2026-12-03T10:00:00Z',
              'category': body['category'] ?? 'Food & Dining',
              'status': 'completed',
              'userContext': {
                'note': body['note'] ?? '',
                'tags': body['tags'] ?? [],
              },
            },
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final client = await _createAuthedClient(mockHttp);
    final page = await client.fetchTransactions(status: 'needs_context');
    expect(page.needsContextCount, 1);
    expect(page.transactions.first.displayMerchant, 'Swiggy');

    final updated = await client.updateTransactionContext(
      'tx1',
      note: 'Lunch',
      tags: ['#food'],
      category: 'Food & Dining',
    );
    expect(updated.status, 'completed');
    expect(updated.note, 'Lunch');
    expect(updated.tags, ['#food']);
  });

  test('ApiClient fetchAnomalies, fetchSubscriptions, askInsight, fetchInsights',
      () async {
    final mockHttp = MockClient((req) async {
      if (req.method == 'GET' && req.url.path == '/api/analytics/anomalies') {
        return http.Response(
          jsonEncode({
            'anomalies': [
              {
                'id': 'tx9',
                'direction': 'debit',
                'amount': 8500.0,
                'merchantRaw': 'APPLE STORE',
                'merchantNormalized': 'Apple Store',
                'dedupeKey': 'dk9',
                'occurredAt': '2026-12-02T12:00:00Z',
                'category': 'Shopping',
                'status': 'completed',
                'isAnomaly': true,
                'anomalyReason': '3.4x above typical Shopping spend',
              },
            ],
          }),
          200,
        );
      }
      if (req.method == 'GET' && req.url.path == '/api/subscriptions') {
        return http.Response(
          jsonEncode({
            'subscriptions': [
              {
                'id': 'sub1',
                'merchantNormalized': 'Netflix',
                'averageAmount': 649.0,
                'cadenceDays': 30,
                'nextExpectedDate': '2026-12-20T00:00:00Z',
                'confidence': 0.92,
                'transactionIds': ['tx2'],
              },
            ],
          }),
          200,
        );
      }
      if (req.method == 'POST' && req.url.path == '/api/insights/ask') {
        return http.Response(
          jsonEncode({
            'answer': 'Your food spend increased due to weekend orders.',
            'citedTransactionIds': ['674f00000000000000000001'],
            'insight': {
              'id': 'ins1',
              'type': 'qa',
              'title': 'Why did spend jump?',
              'narrative': 'Your food spend increased due to weekend orders.',
              'citedTransactionIds': ['674f00000000000000000001'],
              'period': '2026-12',
              'createdAt': '2026-12-03T12:00:00Z',
            },
          }),
          200,
        );
      }
      if (req.method == 'GET' && req.url.path == '/api/insights') {
        return http.Response(
          jsonEncode({
            'insights': [
              {
                'id': 'ins0',
                'type': 'qa',
                'title': 'Previous question',
                'narrative': 'Previous answer',
                'citedTransactionIds': [],
                'period': '2026-12',
                'createdAt': '2026-12-01T12:00:00Z',
              },
            ],
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final client = await _createAuthedClient(mockHttp);
    final anomalies = await client.fetchAnomalies();
    expect(anomalies.length, 1);
    expect(anomalies.first.anomalyReason, '3.4x above typical Shopping spend');

    final subs = await client.fetchSubscriptions();
    expect(subs.length, 1);
    expect(subs.first.merchantNormalized, 'Netflix');

    final ask = await client.askInsight('Why did spend jump?');
    expect(ask.citedTransactionIds.length, 1);

    final insights = await client.fetchInsights();
    expect(insights.length, 1);
  });

  test('ApiClient persists runtime Server URL across logout and parses projectedTotal & syncedCount',
      () async {
    final storage = _InMemoryTokenStorage();
    await storage.write('smart_track_access_token', 'access-123');
    await storage.write('smart_track_refresh_token', 'refresh-123');

    final mockHttp = MockClient((req) async {
      if (req.method == 'POST' && req.url.path == '/api/auth/logout') {
        return http.Response('{}', 200);
      }
      if (req.method == 'GET' && req.url.path == '/api/analytics/overview') {
        expect(req.url.host, '192.168.43.10');
        expect(req.url.port, 4000);
        return http.Response(
          jsonEncode({
            'month': '2026-12',
            'totalSpend': 1200.0,
            'totalCredit': 0.0,
            'needsContextCount': 1,
            'categoryBreakdown': [],
            'forecast': {
              'projectedTotal': 4800.0,
              'currentSpend': 1200.0,
              'daysElapsed': 7,
              'daysInMonth': 31,
              'method': 'daily_run_rate',
            },
          }),
          200,
        );
      }
      if (req.method == 'POST' && req.url.path == '/api/accounts') {
        return http.Response(
          jsonEncode({
            'account': {
              'id': 'acc2',
              'bankName': 'HDFC',
              'accountLast4': '8899',
              'manualBalance': 25000.0,
            },
          }),
          201,
        );
      }
      return http.Response('{}', 404);
    });

    final client = ApiClient(httpClient: mockHttp, tokenStorage: storage);
    await client.setServerUrl('http://192.168.43.10:4000/');
    expect(client.baseUrl, 'http://192.168.43.10:4000');

    await client.logout();
    final reloaded = ApiClient(httpClient: mockHttp, tokenStorage: storage);
    await reloaded.initServerUrl();
    expect(reloaded.baseUrl, 'http://192.168.43.10:4000');

    await storage.write('smart_track_access_token', 'access-456');
    final overview = await reloaded.fetchOverview();
    expect(overview.forecast.projectedSpend, 4800.0);

    final created = await reloaded.createAccount(
      bankName: 'HDFC',
      accountLast4: '8899',
      manualBalance: 25000.0,
    );
    expect(created.shortLabel, 'HDFC •8899');
  });
}
