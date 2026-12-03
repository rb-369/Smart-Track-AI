import 'package:intl/intl.dart';

final NumberFormat _inrFormat = NumberFormat.currency(
  locale: 'en_IN',
  symbol: '₹',
  decimalDigits: 2,
);

final DateFormat _shortDateFormat = DateFormat('d MMM, HH:mm');
final DateFormat _dayMonthFormat = DateFormat('d MMM yyyy');

/// Formats an amount in Indian Rupees (e.g. `₹1,250.00`).
String formatInr(double amount) => _inrFormat.format(amount);

/// Formats a signed transaction amount (e.g. `-₹100.00` or `+₹500.00`).
String formatSignedInr(double amount, {required bool isDebit}) {
  final formatted = _inrFormat.format(amount.abs());
  return isDebit ? '-$formatted' : '+$formatted';
}

/// Formats a timestamp for transaction rows.
String formatShortTimestamp(DateTime dt) =>
    _shortDateFormat.format(dt.toLocal());

/// Formats a date for subscriptions & anomalies.
String formatDayMonth(DateTime dt) => _dayMonthFormat.format(dt.toLocal());
