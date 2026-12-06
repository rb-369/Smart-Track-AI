import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_track_mobile/screens/home_shell.dart';
import 'package:smart_track_mobile/screens/insights_tab.dart';
import 'package:smart_track_mobile/services/api_client.dart';
import 'package:smart_track_mobile/services/local_queue.dart';
import 'package:smart_track_mobile/services/sms_capture_service.dart';
import 'package:smart_track_mobile/theme/app_theme.dart';

class _InMemoryTokenStorage implements TokenStorage {
  final Map<String, String> _store = {};

  @override
  Future<void> deleteAll() async => _store.clear();

  @override
  Future<String?> read(String key) async => _store[key];

  @override
  Future<void> write(String key, String value) async => _store[key] = value;
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  testWidgets(
      'HomeShell renders 4 tabs, updates balance, saves inbox context, filters transactions, and asks AI insight',
      (WidgetTester tester) async {
    var manualBalance = 14000.0;
    var txStatus = 'needs_context';
    var needsContextCount = 1;

    final mockHttp = MockClient((req) async {
      if (req.method == 'GET' && req.url.path == '/api/analytics/overview') {
        return http.Response(
          jsonEncode({
            'month': '2026-12',
            'totalSpend': 3200.0,
            'totalCredit': 15000.0,
            'needsContextCount': needsContextCount,
            'categoryBreakdown': [
              {'category': 'Food & Dining', 'amount': 2200.0, 'count': 3},
              {'category': 'Transport', 'amount': 1000.0, 'count': 2},
            ],
            'forecast': {
              'projectedSpend': 6400.0,
              'currentSpend': 3200.0,
              'daysElapsed': 15,
              'daysInMonth': 30,
            },
          }),
          200,
        );
      }

      if (req.method == 'GET' && req.url.path == '/api/analytics/trends') {
        return http.Response(
          jsonEncode({
            'month': '2026-12',
            'totalSpend': 3200.0,
            'totalCredit': 15000.0,
            'savingsRate': 78.7,
            'activeSpendDays': 4,
            'categoryBreakdown': [
              {'category': 'Food & Dining', 'amount': 2200.0, 'count': 3},
              {'category': 'Transport', 'amount': 1000.0, 'count': 2},
            ],
            'monthlyTrend': [
              {'month': '2026-11', 'totalSpend': 2100.0, 'totalCredit': 14000.0, 'txCount': 4},
              {'month': '2026-12', 'totalSpend': 3200.0, 'totalCredit': 15000.0, 'txCount': 5},
            ],
            'weeklyBreakdown': [
              {'weekLabel': 'W1 (1-7)', 'startDay': 1, 'endDay': 7, 'totalSpend': 3200.0, 'totalCredit': 15000.0, 'txCount': 5},
            ],
            'weekdayBreakdown': [
              {'day': 'Mon', 'totalSpend': 1200.0, 'totalCredit': 0.0, 'count': 2},
              {'day': 'Tue', 'totalSpend': 2000.0, 'totalCredit': 0.0, 'count': 3},
            ],
            'dailyHeatmap': [
              {'date': '2026-12-01', 'day': 1, 'weekday': 1, 'debit': 1200.0, 'credit': 15000.0, 'count': 2},
            ],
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
                'manualBalance': manualBalance,
              },
            ],
          }),
          200,
        );
      }

      if (req.method == 'PATCH' &&
          req.url.path == '/api/accounts/acc1/balance') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        manualBalance = (body['manualBalance'] as num).toDouble();
        return http.Response(
          jsonEncode({
            'account': {
              'id': 'acc1',
              'bankName': 'IOB',
              'accountLast4': '52',
              'manualBalance': manualBalance,
            },
          }),
          200,
        );
      }

      if (req.method == 'GET' && req.url.path == '/api/transactions') {
        final statusFilter = req.url.queryParameters['status'];
        final tx = {
          'id': 'tx1',
          'accountId': 'acc1',
          'direction': 'debit',
          'amount': 250.0,
          'merchantRaw': 'ZOMATO',
          'merchantNormalized': 'Zomato',
          'dedupeKey': 'dk1',
          'occurredAt': '2026-12-03T10:30:00Z',
          'rawSmsMasked': 'Debited Rs.250 at ZOMATO via UPI',
          'category': 'Food & Dining',
          'status': txStatus,
          'userContext': {'note': '', 'tags': []},
        };
        final list = (statusFilter == null || statusFilter == txStatus)
            ? [tx]
            : [];
        return http.Response(
          jsonEncode({
            'needsContextCount': needsContextCount,
            'transactions': list,
          }),
          200,
        );
      }

      if (req.method == 'PATCH' &&
          req.url.path == '/api/transactions/tx1/context') {
        txStatus = 'completed';
        needsContextCount = 0;
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'transaction': {
              'id': 'tx1',
              'accountId': 'acc1',
              'direction': 'debit',
              'amount': 250.0,
              'merchantRaw': 'ZOMATO',
              'merchantNormalized': 'Zomato',
              'dedupeKey': 'dk1',
              'occurredAt': '2026-12-03T10:30:00Z',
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

      if (req.method == 'GET' && req.url.path == '/api/analytics/anomalies') {
        return http.Response(
          jsonEncode({
            'anomalies': [
              {
                'id': 'tx2',
                'direction': 'debit',
                'amount': 9500.0,
                'merchantRaw': 'FLIGHT',
                'merchantNormalized': 'IndiGo',
                'dedupeKey': 'dk2',
                'occurredAt': '2026-12-02T09:00:00Z',
                'category': 'Transport',
                'status': 'completed',
                'isAnomaly': true,
                'anomalyReason': 'Unusually high travel charge',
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
                'merchantNormalized': 'Spotify',
                'averageAmount': 119.0,
                'cadenceDays': 30,
                'nextExpectedDate': '2026-12-25T00:00:00Z',
                'confidence': 0.9,
              },
            ],
          }),
          200,
        );
      }

      if (req.method == 'GET' && req.url.path == '/api/insights') {
        return http.Response(jsonEncode({'insights': []}), 200);
      }

      if (req.method == 'POST' && req.url.path == '/api/insights/ask') {
        return http.Response(
          jsonEncode({
            'answer': 'You spent INR 2,200.00 on Food & Dining.',
            'citedTransactionIds': ['674f00000000000000000001'],
            'insight': {
              'id': 'ins1',
              'type': 'qa',
              'title': 'How much on food?',
              'narrative': 'You spent INR 2,200.00 on Food & Dining.',
              'citedTransactionIds': ['674f00000000000000000001'],
              'period': '2026-12',
              'createdAt': '2026-12-03T12:00:00Z',
            },
          }),
          200,
        );
      }

      return http.Response('{}', 404);
    });

    final storage = _InMemoryTokenStorage();
    await storage.write('smart_track_access_token', 'token-1');
    final apiClient = ApiClient(
      baseUrl: 'http://localhost:4000',
      httpClient: mockHttp,
      tokenStorage: storage,
    );
    final smsCapture = MethodChannelSmsCaptureService();
    addTearDown(smsCapture.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: HomeShell(
          user: const AuthUser(
            id: 'u1',
            email: 'u1@test.com',
            name: 'Rudra',
          ),
          apiClient: apiClient,
          queue: LocalQueueService(),
          smsCapture: smsCapture,
          onLogout: () {},
        ),
      ),
    );

    await tester.pumpAndSettle();

    // 1. Overview tab assertions
    expect(find.text('Scan SMS & Sync'), findsOneWidget);
    expect(find.text('Monthly Spend vs. Forecast Pace'), findsOneWidget);
    expect(find.text('IOB •52'), findsOneWidget);

    // Edit manual balance dialog
    await tester.tap(find.text('IOB •52'));
    await tester.pumpAndSettle();
    expect(find.text('Update IOB •52 Balance'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '18500');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(manualBalance, 18500.0);

    await tester.scrollUntilVisible(
      find.text('Category Breakdown'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Category Breakdown'), findsOneWidget);
    expect(find.text('Food & Dining'), findsOneWidget);

    // 2. Inbox tab assertions
    await tester.tap(find.text('Inbox'));
    await tester.pumpAndSettle();
    expect(find.text('Zomato'), findsWidgets);
    expect(find.text('#food'), findsOneWidget);
    expect(find.text('#split'), findsOneWidget);

    await tester.tap(find.text('#food'));
    await tester.enterText(find.byType(TextField).last, 'Dinner');
    await tester.tap(find.text('Save Context'));
    await tester.pumpAndSettle();
    expect(find.text('All caught up'), findsOneWidget);

    // 3. Transactions tab assertions
    await tester.tap(find.text('Transactions'));
    await tester.pumpAndSettle();
    expect(find.text('All'), findsOneWidget);
    expect(find.text('Needs Context'), findsOneWidget);
    expect(find.text('Completed'), findsOneWidget);

    // 4. Insights tab assertions
    await tester.tap(find.text('Insights'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Why did my spending jump this month?'),
      'How much on food?',
    );
    await tester.ensureVisible(find.text('Ask AI'));
    await tester.tap(find.text('Ask AI'));
    await tester.pumpAndSettle();
    expect(find.text('Grounded in 1 transaction'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Spotify'),
      200,
      scrollable: find.descendant(
        of: find.byType(InsightsTab),
        matching: find.byType(Scrollable),
      ).first,
    );
    expect(find.text('Flagged Anomalies'), findsOneWidget);
    expect(find.text('Unusually high travel charge'), findsOneWidget);
    expect(find.text('Detected Recurring Subscriptions'), findsOneWidget);
    expect(find.text('Spotify'), findsOneWidget);

    // 5. Analytics tab assertions
    await tester.tap(find.text('Analytics'));
    await tester.pumpAndSettle();
    expect(find.text('Savings Rate'), findsOneWidget);
    expect(find.text('78.7%'), findsOneWidget);
  });
}
