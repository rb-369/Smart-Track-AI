import 'dart:convert';
import 'package:crypto/crypto.dart';

/// Parsed representation of an Indian bank / UPI transaction SMS.
class ParsedSmsTransaction {
  const ParsedSmsTransaction({
    required this.direction,
    required this.amount,
    this.currency = 'INR',
    required this.merchantRaw,
    this.refId,
    required this.bankName,
    required this.accountLast4,
    required this.occurredAt,
    required this.rawSmsMasked,
    this.rawSmsBalance,
    required this.dedupeKey,
  });

  final String direction; // "debit" | "credit"
  final double amount;
  final String currency;
  final String merchantRaw;
  final String? refId;
  final String bankName;
  final String accountLast4;
  final DateTime occurredAt;
  final String rawSmsMasked;
  final double? rawSmsBalance;
  final String dedupeKey;

  /// Computes deterministic SHA-256 deduplication key per specs/data-and-sync.md.
  static String buildDedupeKey({
    required String userId,
    required String direction,
    required double amount,
    required String accountLast4,
    required DateTime occurredAt,
    String? refId,
  }) {
    final amountStr = amount.toStringAsFixed(2);
    final normalizedRef = refId?.trim();
    final String rawInput;
    if (normalizedRef != null && normalizedRef.isNotEmpty) {
      rawInput = '$userId|$normalizedRef|$amountStr|$direction';
    } else {
      final utc = occurredAt.toUtc();
      final floored = DateTime.utc(
        utc.year,
        utc.month,
        utc.day,
        utc.hour,
        utc.minute,
      ).toIso8601String();
      rawInput = '$userId|$accountLast4|$amountStr|$direction|$floored';
    }
    return sha256.convert(utf8.encode(rawInput)).toString();
  }

  /// Recomputes [dedupeKey] scoped to a specific [userId].
  String computeDedupeKey(String userId) => buildDedupeKey(
        userId: userId,
        direction: direction,
        amount: amount,
        accountLast4: accountLast4,
        occurredAt: occurredAt,
        refId: refId,
      );

  /// Serializes this transaction for `POST /api/transactions/sync`.
  Map<String, dynamic> toSyncJson({String? userId}) {
    final effectiveKey =
        (userId != null && userId.isNotEmpty) ? computeDedupeKey(userId) : dedupeKey;
    return {
      'direction': direction,
      'amount': amount,
      'currency': currency,
      'merchantRaw': merchantRaw,
      'refId': refId,
      'bankName': bankName,
      'accountLast4': accountLast4,
      'occurredAt': occurredAt.toUtc().toIso8601String(),
      'source': 'bank_sms',
      'rawSmsMasked': rawSmsMasked,
      'rawSmsBalance': rawSmsBalance,
      'dedupeKey': effectiveKey,
    };
  }

  factory ParsedSmsTransaction.fromJson(Map<String, dynamic> json) {
    return ParsedSmsTransaction(
      direction: json['direction'] as String,
      amount: (json['amount'] as num).toDouble(),
      currency: (json['currency'] as String?) ?? 'INR',
      merchantRaw: (json['merchantRaw'] as String?) ?? 'Unknown',
      refId: json['refId'] as String?,
      bankName: (json['bankName'] as String?) ?? 'UNKNOWN',
      accountLast4: (json['accountLast4'] as String?) ?? 'XXXX',
      occurredAt: DateTime.parse(json['occurredAt'] as String),
      rawSmsMasked: (json['rawSmsMasked'] as String?) ?? '',
      rawSmsBalance: (json['rawSmsBalance'] as num?)?.toDouble(),
      dedupeKey: json['dedupeKey'] as String,
    );
  }
}

/// Pure Dart parser for Indian bank & UPI transaction SMS messages.
abstract final class BankSmsParser {
  static final RegExp _rejectOtpOrPromo = RegExp(
    r'\b(otp|one[\s-]?time\s+password|verification\s+code|passcode|login\s+code|'
    r'pre-?approved|loan\s+offer|cashback\s+offer|apply\s+now|click\s+here|'
    r'congratulations|emi\s+available|declined|unsuccessful|insufficient\s+balance|'
    r'order\s+delivered|out\s+for\s+delivery|arriving\s+today|track\s+your\s+order)\b',
    caseSensitive: false,
  );

  static final RegExp _debitPrimaryPattern = RegExp(
    r'\b(debited\s+(?:from|for|by)|is\s+debited|acct?\s+[\w*X]+\s+debited|'
    r'a/c\s+[\w*X]+\s+debited|amt\s+sent|spent|paid\s+to|withdrawn|'
    r'sent\s+(?:rs\.?|inr|₹)|payment\s+of\s+(?:rs\.?|inr|₹)|'
    r'txn\s+of\s+(?:rs\.?|inr|₹)\s*[\d,]+(?:\.\d{1,2})?\s+(?:done|made|at|to))\b',
    caseSensitive: false,
  );

  static final RegExp _creditPrimaryPattern = RegExp(
    r'\b(credited\s+(?:to|with|by|for)|is\s+credited|has\s+been\s+credited|'
    r'acct?\s+[\w*X]+\s+credited|a/c\s+[\w*X]+\s+credited|'
    r'(?:amt|amount|money)\s+received|received\s+(?:rs\.?|inr|₹)|'
    r'deposited\s+(?:in|to)|cr\.?\s+to|neft\s+cr|imps\s+cr)\b',
    caseSensitive: false,
  );

  static final RegExp _debitGeneric = RegExp(
    r'\b(debited|spent|paid|withdrawn|sent)\b',
    caseSensitive: false,
  );

  static final RegExp _creditGeneric = RegExp(
    r'\b(credited|received|deposited|refunded)\b',
    caseSensitive: false,
  );

  static final RegExp _balanceRegex = RegExp(
    r'(?:avl\.?\s*bal(?:ance)?|avail\.?\s*bal(?:ance)?|available\s+balance|bal(?:ance)?)\s*[:\-]?\s*(?:rs\.?|inr|₹)?\s*([\d,]+(?:\.\d{1,2})?)',
    caseSensitive: false,
  );

  static final RegExp _amountCurrencyFirst = RegExp(
    r'(?:rs\.?|inr|₹)\s*([\d,]+(?:\.\d{1,2})?)',
    caseSensitive: false,
  );

  static final RegExp _amountActionFirst = RegExp(
    r'(?:debited|credited)\s+(?:by|for|with)\s+(?:rs\.?|inr|₹)?\s*([\d,]+(?:\.\d{1,2})?)',
    caseSensitive: false,
  );

  static final RegExp _accountRegex = RegExp(
    r'(?:a/c(?:\s*no\.?)?|acct(?:\s*no\.?)?|account(?:\s*no\.?)?|card)\s*[:#]?\s*([xX*\d]{3,16})',
    caseSensitive: false,
  );

  static final RegExp _refRegex = RegExp(
    r'(?:upi\s*ref(?:\s*no\.?)?|ref(?:\s*no\.?)?|utr(?:\s*no\.?)?|txn\s*(?:id|ref)|upi)\s*[:#\-]?\s*([A-Za-z0-9]{6,24})',
    caseSensitive: false,
  );

  static final RegExp _upiPathRegex = RegExp(
    r'UPI/(?:P2M|P2A|P2P)/([A-Za-z0-9]+)/([^/.,;\n]+)',
    caseSensitive: false,
  );

  /// Parses [body] into a [ParsedSmsTransaction] or returns `null` if not a valid
  /// bank debit/credit transaction SMS.
  static ParsedSmsTransaction? parse(
    String body, {
    String? sender,
    DateTime? receivedAt,
    String userId = '',
  }) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return null;

    if (_rejectOtpOrPromo.hasMatch(trimmed)) {
      return null;
    }

    final direction = _extractDirection(trimmed);
    if (direction == null) return null;

    final rawSmsBalance = _extractBalance(trimmed);
    final amount = _extractTransactionAmount(trimmed);
    if (amount == null || amount <= 0) return null;

    final bankName = _extractBankName(trimmed, sender);
    final accountLast4 = _extractAccountLast4(trimmed);
    final refId = _extractRefId(trimmed);
    final merchantRaw = _extractMerchant(trimmed, direction);
    final occurredAt = _extractDate(trimmed, receivedAt);
    final rawSmsMasked = _maskAccountDigits(trimmed);

    final dedupeKey = ParsedSmsTransaction.buildDedupeKey(
      userId: userId,
      direction: direction,
      amount: amount,
      accountLast4: accountLast4,
      occurredAt: occurredAt,
      refId: refId,
    );

    return ParsedSmsTransaction(
      direction: direction,
      amount: amount,
      currency: 'INR',
      merchantRaw: merchantRaw,
      refId: refId,
      bankName: bankName,
      accountLast4: accountLast4,
      occurredAt: occurredAt,
      rawSmsMasked: rawSmsMasked,
      rawSmsBalance: rawSmsBalance,
      dedupeKey: dedupeKey,
    );
  }

  static String? _extractDirection(String text) {
    final debitPrimary = _debitPrimaryPattern.firstMatch(text);
    final creditPrimary = _creditPrimaryPattern.firstMatch(text);
    if (debitPrimary != null && creditPrimary != null) {
      return debitPrimary.start <= creditPrimary.start ? 'debit' : 'credit';
    }
    if (debitPrimary != null) return 'debit';
    if (creditPrimary != null) return 'credit';

    final debitGen = _debitGeneric.firstMatch(text);
    final creditGen = _creditGeneric.firstMatch(text);
    if (debitGen != null && creditGen != null) {
      return debitGen.start <= creditGen.start ? 'debit' : 'credit';
    }
    if (debitGen != null) return 'debit';
    if (creditGen != null) return 'credit';
    return null;
  }

  static double? _extractBalance(String text) {
    final match = _balanceRegex.firstMatch(text);
    if (match == null) return null;
    return _parseAmount(match.group(1));
  }

  static double? _extractTransactionAmount(String text) {
    // Strip balance clause first so we never mistake Avl Bal for transaction amount.
    final withoutBalance = text.replaceAll(_balanceRegex, ' ');

    final actionMatch = _amountActionFirst.firstMatch(withoutBalance);
    if (actionMatch != null) {
      final val = _parseAmount(actionMatch.group(1));
      if (val != null && val > 0) return val;
    }

    final currencyMatch = _amountCurrencyFirst.firstMatch(withoutBalance);
    if (currencyMatch != null) {
      final val = _parseAmount(currencyMatch.group(1));
      if (val != null && val > 0) return val;
    }
    return null;
  }

  static double? _parseAmount(String? raw) {
    if (raw == null) return null;
    return double.tryParse(raw.replaceAll(',', ''));
  }

  static String _extractAccountLast4(String text) {
    final match = _accountRegex.firstMatch(text);
    if (match != null) {
      var token = match.group(1) ?? '';
      token = token.replaceAll('*', '');
      if (token.length >= 4) {
        return token.substring(token.length - 4);
      }
      if (token.isNotEmpty) return token;
    }
    return 'XXXX';
  }

  static String _extractBankName(String text, String? sender) {
    final upper = '${text.toUpperCase()} ${(sender ?? '').toUpperCase()}';
    const banks = <String, List<String>>{
      'IOB': ['IOB', 'INDIAN OVERSEAS'],
      'HDFC': ['HDFC'],
      'SBI': ['SBI', 'STATE BANK'],
      'ICICI': ['ICICI'],
      'Axis': ['AXIS'],
      'Kotak': ['KOTAK'],
      'PNB': ['PNB', 'PUNJAB NATIONAL'],
      'BOB': ['BOB', 'BANK OF BARODA'],
      'IDFC': ['IDFC'],
      'Yes Bank': ['YES BANK', 'YESBNK'],
      'IndusInd': ['INDUSIND'],
      'Canara': ['CANARA', 'CANBNK'],
      'Union Bank': ['UNION BANK', 'UBOI'],
      'Federal Bank': ['FEDERAL', 'FEDBNK'],
      'Indian Bank': ['INDIAN BANK', 'INDBNK'],
      'Bank of India': ['BANK OF INDIA', 'BOI'],
      'IDBI': ['IDBI'],
      'RBL': ['RBL'],
      'AU Bank': ['AU BANK', 'AUBANK'],
    };

    for (final entry in banks.entries) {
      for (final keyword in entry.value) {
        if (upper.contains(keyword)) {
          return entry.key;
        }
      }
    }

    if (sender != null && sender.trim().isNotEmpty) {
      final cleaned = sender.replaceFirst(RegExp(r'^[A-Za-z]{2}-'), '').trim();
      final looksLikeBankSender = RegExp(
        r'(?:BK|BNK|BANK|PAY)$',
        caseSensitive: false,
      ).hasMatch(cleaned);
      final hasBankContext = RegExp(
        r'\b(?:a/c|acct|account|avl\.?\s*bal|neft|imps|rtgs)\b',
        caseSensitive: false,
      ).hasMatch(text);
      if (cleaned.isNotEmpty && (looksLikeBankSender || hasBankContext)) {
        return cleaned;
      }
    }
    return 'BANK';
  }

  static String? _extractRefId(String text) {
    final upiPath = _upiPathRegex.firstMatch(text);
    if (upiPath != null) {
      return upiPath.group(1);
    }
    final match = _refRegex.firstMatch(text);
    return match?.group(1);
  }

  static String _extractMerchant(String text, String direction) {
    // 1. IOB / generic style: "for payee <merchant> for Rs." or "by payer <sender>"
    final payeeMatch = RegExp(
      r'\b(?:for\s+payee|by\s+payer|from\s+payer)\s+([^\s,;]+(?:\s+[^\s,;]+)*?)(?=\s+(?:for|on|ref|utr|upi|if\s+not)\b|[.,;]|$)',
      caseSensitive: false,
    ).firstMatch(text);
    if (payeeMatch != null) {
      return payeeMatch.group(1)!.trim();
    }

    // 2. UPI/P2M/<ref>/<merchant>
    final upiPath = _upiPathRegex.firstMatch(text);
    if (upiPath != null) {
      return upiPath.group(2)!.trim();
    }

    // 3. ICICI style: "; <MERCHANT> credited."
    if (direction == 'debit') {
      final iciciCredited = RegExp(
        r';\s*([A-Za-z0-9@._&\-\s]{2,40}?)\s+credited\b',
        caseSensitive: false,
      ).firstMatch(text);
      if (iciciCredited != null) {
        return iciciCredited.group(1)!.trim();
      }
    }

    // 4. VPA <vpa@bank>
    final vpaMatch = RegExp(
      r'\bVPA\s+([A-Za-z0-9._\-]+@[A-Za-z0-9]+)',
      caseSensitive: false,
    ).firstMatch(text);
    if (vpaMatch != null) {
      return vpaMatch.group(1)!.trim();
    }

    // 5. Generic "trf to / to / at / from / by <merchant>"
    if (direction == 'credit') {
      final fromMatch = RegExp(
        r'\bfrom\s+([A-Za-z0-9@._&\-\s]{2,40}?)(?=\s+(?:on|ref|utr|upi|info|avl|avail|if\s+not|for\s+(?:rs\.?|inr|₹))\b|[.,;]|$)',
        caseSensitive: false,
      ).firstMatch(text);
      if (fromMatch != null) {
        final candidate = fromMatch.group(1)!.trim();
        if (!RegExp(r'^(?:your|a/c|acct|hdfc|sbi|icici|axis|rs\.?|inr)', caseSensitive: false)
            .hasMatch(candidate)) {
          return candidate;
        }
      }
      final byMatch = RegExp(
        r'\bby\s+([A-Za-z0-9@._&\-\s]{2,40}?)(?=\s+(?:on|ref|utr|upi|info|avl|avail|if\s+not|for\s+(?:rs\.?|inr|₹))\b|[.,;]|$)',
        caseSensitive: false,
      ).firstMatch(text);
      if (byMatch != null) {
        final candidate = byMatch.group(1)!.trim();
        if (!RegExp(r'^(?:your|a/c|acct|hdfc|sbi|icici|axis|rs\.?|inr|transfer)', caseSensitive: false)
            .hasMatch(candidate)) {
          return candidate;
        }
      }
    } else {
      final prepMatch = RegExp(
        r'\b(?:trf\s+to|paid\s+to|to|at)\s+([A-Za-z0-9@._&\-\s]{2,40}?)(?=\s+(?:on|ref|utr|upi|info|avl|avail|if\s+not|from\s+a/c)\b|[.,;]|$)',
        caseSensitive: false,
      ).firstMatch(text);
      if (prepMatch != null) {
        final candidate = prepMatch.group(1)!.trim();
        if (!RegExp(r'^(?:your|a/c|acct|hdfc|sbi|icici|axis)', caseSensitive: false)
            .hasMatch(candidate)) {
          return candidate;
        }
      }
    }

    // 6. Bare UPI VPA fallback (e.g. rahul@okicici or 987xxxxx@ybl)
    final bareVpa = RegExp(
      r'\b([A-Za-z0-9._\-!]{2,32}@[A-Za-z0-9]{2,16})\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (bareVpa != null) {
      return bareVpa.group(1)!.trim();
    }

    return 'Unknown';
  }

  static DateTime _extractDate(String text, DateTime? fallback) {
    // ISO YYYY-MM-DD
    final isoMatch = RegExp(r'\b(\d{4})-(\d{2})-(\d{2})\b').firstMatch(text);
    if (isoMatch != null) {
      final year = int.parse(isoMatch.group(1)!);
      final month = int.parse(isoMatch.group(2)!);
      final day = int.parse(isoMatch.group(3)!);
      return _mergeWithFallbackTime(year, month, day, fallback);
    }

    // DD-MM-YYYY or DD/MM/YYYY or DD-MM-YY or DD/MM/YY
    final dmyMatch =
        RegExp(r'\b(\d{1,2})[-/](\d{1,2})[-/](\d{2,4})\b').firstMatch(text);
    if (dmyMatch != null) {
      final day = int.parse(dmyMatch.group(1)!);
      final month = int.parse(dmyMatch.group(2)!);
      var year = int.parse(dmyMatch.group(3)!);
      if (year < 100) year += 2000;
      if (month >= 1 && month <= 12 && day >= 1 && day <= 31) {
        return _mergeWithFallbackTime(year, month, day, fallback);
      }
    }

    // DD-Mon-YY / DDMonYY / DD-Mon-YYYY
    final monMatch = RegExp(
      r'\b(\d{1,2})[\s-]?(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*[\s-]?(\d{2,4})\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (monMatch != null) {
      final day = int.parse(monMatch.group(1)!);
      final month = _monthIndex(monMatch.group(2)!);
      var year = int.parse(monMatch.group(3)!);
      if (year < 100) year += 2000;
      if (month != null && day >= 1 && day <= 31) {
        return _mergeWithFallbackTime(year, month, day, fallback);
      }
    }

    return fallback ?? DateTime.now().toUtc();
  }

  static DateTime _mergeWithFallbackTime(
    int year,
    int month,
    int day,
    DateTime? fallback,
  ) {
    if (fallback != null &&
        fallback.year == year &&
        fallback.month == month &&
        fallback.day == day) {
      return fallback;
    }
    return DateTime.utc(year, month, day);
  }

  static int? _monthIndex(String abbr) {
    const months = {
      'jan': 1,
      'feb': 2,
      'mar': 3,
      'apr': 4,
      'may': 5,
      'jun': 6,
      'jul': 7,
      'aug': 8,
      'sep': 9,
      'oct': 10,
      'nov': 11,
      'dec': 12,
    };
    return months[abbr.substring(0, 3).toLowerCase()];
  }

  static String _maskAccountDigits(String text) {
    return text.replaceAllMapped(_accountRegex, (m) {
      final full = m.group(0)!;
      final acct = m.group(1)!;
      if (acct.length <= 4) return full;
      final visible = acct.substring(acct.length - 4);
      final maskedPrefix = 'X' * (acct.length - 4);
      return full.replaceFirst(acct, '$maskedPrefix$visible');
    });
  }
}
