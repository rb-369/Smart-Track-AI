import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import 'local_queue.dart';
import 'sms_parser.dart';

/// Raw SMS message returned by the platform SMS reader or broadcast receiver.
class RawSmsMessage {
  const RawSmsMessage({
    required this.body,
    this.sender,
    this.receivedAt,
  });

  final String body;
  final String? sender;
  final DateTime? receivedAt;

  factory RawSmsMessage.fromMap(Map<dynamic, dynamic> map) {
    final millis = map['date'];
    DateTime? dt;
    if (millis is int) {
      dt = DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
    } else if (millis is num) {
      dt = DateTime.fromMillisecondsSinceEpoch(millis.toInt(), isUtc: true);
    }
    return RawSmsMessage(
      body: (map['body'] as String?) ?? '',
      sender: map['address'] as String?,
      receivedAt: dt,
    );
  }
}

/// Platform-agnostic interface for SMS permission & capture.
abstract class SmsCaptureService {
  Future<bool> requestSmsPermission();
  Future<List<RawSmsMessage>> readRecentSms({int limit = 1000, DateTime? since});
  Stream<RawSmsMessage> get onSmsReceived;
}

/// Android `MethodChannel("com.smarttrack/sms")` implementation.
class MethodChannelSmsCaptureService implements SmsCaptureService {
  MethodChannelSmsCaptureService({
    MethodChannel? channel,
  }) : _channel = channel ?? const MethodChannel('com.smarttrack/sms') {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  final MethodChannel _channel;
  final StreamController<RawSmsMessage> _incomingController =
      StreamController<RawSmsMessage>.broadcast();

  @override
  Stream<RawSmsMessage> get onSmsReceived => _incomingController.stream;

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onSmsReceived' && call.arguments is Map) {
      final msg = RawSmsMessage.fromMap(call.arguments as Map<dynamic, dynamic>);
      if (msg.body.isNotEmpty) {
        _incomingController.add(msg);
      }
    }
  }

  @override
  Future<bool> requestSmsPermission() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    final status = await Permission.sms.request();
    return status.isGranted;
  }

  @override
  Future<List<RawSmsMessage>> readRecentSms({int limit = 1000, DateTime? since}) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const [];
    }
    try {
      final args = <String, dynamic>{'limit': limit};
      if (since != null) {
        args['sinceMillis'] = since.toUtc().millisecondsSinceEpoch;
      }
      final result = await _channel.invokeMethod<List<dynamic>>(
        'readRecentSms',
        args,
      );
      if (result == null) return const [];
      return result
          .whereType<Map<dynamic, dynamic>>()
          .map(RawSmsMessage.fromMap)
          .where((m) => m.body.isNotEmpty)
          .toList();
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  /// Reads recent inbox SMS, parses bank transactions, and enqueues them locally.
  Future<int> scanAndQueueRecentSms({
    required LocalQueueService queue,
    String userId = '',
    int limit = 1000,
    DateTime? since,
  }) async {
    final granted = await requestSmsPermission();
    if (!granted) return 0;

    final messages = await readRecentSms(limit: limit, since: since);
    var queuedCount = 0;
    for (final msg in messages) {
      final parsed = BankSmsParser.parse(
        msg.body,
        sender: msg.sender,
        receivedAt: msg.receivedAt,
        userId: userId,
      );
      if (parsed != null) {
        await queue.enqueue(parsed, userId: userId.isNotEmpty ? userId : null);
        queuedCount++;
      }
    }
    return queuedCount;
  }

  void dispose() {
    _incomingController.close();
  }
}
