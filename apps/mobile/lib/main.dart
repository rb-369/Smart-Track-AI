import 'package:flutter/material.dart';

import 'screens/auth_screen.dart';
import 'screens/home_shell.dart';
import 'services/api_client.dart';
import 'services/local_queue.dart';
import 'services/sms_capture_service.dart';
import 'theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SmartTrackApp());
}

class SmartTrackApp extends StatefulWidget {
  const SmartTrackApp({
    super.key,
    this.apiClient,
    this.localQueue,
    this.smsCapture,
  });

  final ApiClient? apiClient;
  final LocalQueueService? localQueue;
  final MethodChannelSmsCaptureService? smsCapture;

  @override
  State<SmartTrackApp> createState() => _SmartTrackAppState();
}

class _SmartTrackAppState extends State<SmartTrackApp> {
  late final ApiClient _apiClient = widget.apiClient ?? ApiClient();
  late final LocalQueueService _queue = widget.localQueue ?? LocalQueueService();
  late final MethodChannelSmsCaptureService _smsCapture =
      widget.smsCapture ?? MethodChannelSmsCaptureService();

  AuthUser? _currentUser;
  bool _checkingSession = true;
  ThemeMode _themeMode = ThemeMode.system;

  @override
  void initState() {
    super.initState();
    _restoreSession();
  }

  Future<void> _restoreSession() async {
    await _apiClient.initServerUrl();
    final hasSession = await _apiClient.hasSession();
    final user = hasSession ? await _apiClient.getStoredUser() : null;
    if (!mounted) return;
    setState(() {
      _currentUser = user;
      _checkingSession = false;
    });
  }

  void _toggleTheme() {
    setState(() {
      final platformDark =
          WidgetsBinding.instance.platformDispatcher.platformBrightness ==
              Brightness.dark;
      final currentlyDark = _themeMode == ThemeMode.dark ||
          (_themeMode == ThemeMode.system && platformDark);
      _themeMode = currentlyDark ? ThemeMode.light : ThemeMode.dark;
    });
  }

  @override
  void dispose() {
    if (widget.smsCapture == null) {
      _smsCapture.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Smart-Track-AI',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: _themeMode,
      home: _checkingSession
          ? const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            )
          : _currentUser == null
              ? AuthScreen(
                  apiClient: _apiClient,
                  onToggleTheme: _toggleTheme,
                  onAuthenticated: (user) {
                    setState(() => _currentUser = user);
                  },
                )
              : HomeShell(
                  user: _currentUser!,
                  apiClient: _apiClient,
                  queue: _queue,
                  smsCapture: _smsCapture,
                  onToggleTheme: _toggleTheme,
                  onLogout: () async {
                    await _apiClient.logout();
                    if (!mounted) return;
                    setState(() => _currentUser = null);
                  },
                ),
    );
  }
}
