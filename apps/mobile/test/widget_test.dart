import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:smart_track_mobile/screens/auth_screen.dart';
import 'package:smart_track_mobile/services/api_client.dart';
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

  testWidgets('AuthScreen renders editorial theme and toggles login/register',
      (WidgetTester tester) async {
    final apiClient = ApiClient(tokenStorage: _InMemoryTokenStorage());

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: AuthScreen(
          apiClient: apiClient,
          onAuthenticated: (_) {},
        ),
      ),
    );

    expect(find.text('Smart-Track-AI'), findsOneWidget);
    expect(find.text('Sign in to your ledger'), findsOneWidget);
    expect(find.text('Sign In'), findsOneWidget);

    await tester.tap(find.text('New to Smart-Track-AI? Create account'));
    await tester.pumpAndSettle();

    expect(find.text('Create your account'), findsOneWidget);
    expect(find.text('Create Account'), findsOneWidget);
  });
}
