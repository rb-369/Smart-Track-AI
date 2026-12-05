import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:smart_track_mobile/services/local_queue.dart';
import 'package:smart_track_mobile/services/sms_parser.dart';

void main() {
  group('BankSmsParser', () {
    test('parses IOB debit SMS accurately', () {
      const sms =
          'Your a/c XXXXX52 debited for payee 865xxxxx!ptyes for Rs. 100.00 on 2026-05-28, ref 651xxxxxxx.If not you, report to your bank immediately-IOB.';

      final parsed = BankSmsParser.parse(sms, userId: 'user-1');
      expect(parsed, isNotNull);
      expect(parsed!.direction, 'debit');
      expect(parsed.amount, 100.0);
      expect(parsed.accountLast4, 'XX52');
      expect(parsed.bankName, 'IOB');
      expect(parsed.merchantRaw, '865xxxxx!ptyes');
      expect(parsed.refId, '651xxxxxxx');
      expect(parsed.occurredAt.year, 2026);
      expect(parsed.occurredAt.month, 5);
      expect(parsed.occurredAt.day, 28);
      expect(parsed.rawSmsBalance, isNull);
    });

    test('parses HDFC debit SMS with VPA and Avl Bal', () {
      const sms =
          'Rs.250.00 debited from a/c **1234 on 28-05-26 to VPA zomato@okaxis (UPI Ref No 412345678901). Avl Bal Rs. 12,450.50';

      final parsed = BankSmsParser.parse(sms, sender: 'HDFCBK');
      expect(parsed, isNotNull);
      expect(parsed!.direction, 'debit');
      expect(parsed.amount, 250.0);
      expect(parsed.bankName, 'HDFC');
      expect(parsed.accountLast4, '1234');
      expect(parsed.merchantRaw, 'zomato@okaxis');
      expect(parsed.refId, '412345678901');
      expect(parsed.rawSmsBalance, 12450.50);
    });

    test('parses HDFC credit SMS with NEFT and Avl Bal', () {
      const sms =
          'INR 15,000.00 credited to HDFC Bank A/c XX5678 on 28-05-2026 by NEFT Ref NEFT123456. Avl Bal: INR 50,000.00';

      final parsed = BankSmsParser.parse(sms);
      expect(parsed, isNotNull);
      expect(parsed!.direction, 'credit');
      expect(parsed.amount, 15000.0);
      expect(parsed.bankName, 'HDFC');
      expect(parsed.accountLast4, '5678');
      expect(parsed.refId, 'NEFT123456');
      expect(parsed.rawSmsBalance, 50000.0);
    });

    test('parses SBI debit UPI/P2M SMS and Avl Bal', () {
      const sms =
          'INR 1,200.00 debited from A/c no. XXXXX5678 on 28-05-26 towards UPI/P2M/412345678903/BLINKIT. Avl Bal: Rs. 9,800.00 -SBI';

      final parsed = BankSmsParser.parse(sms);
      expect(parsed, isNotNull);
      expect(parsed!.direction, 'debit');
      expect(parsed.amount, 1200.0);
      expect(parsed.bankName, 'SBI');
      expect(parsed.accountLast4, '5678');
      expect(parsed.merchantRaw, 'BLINKIT');
      expect(parsed.refId, '412345678903');
      expect(parsed.rawSmsBalance, 9800.0);
    });

    test('parses SBI credit SMS', () {
      const sms =
          'Your A/C XXXXX123456 Credited INR 2,500.00 on 28/05/26 -Deposit by transfer from RAHUL SHARMA. Avl Bal INR 18,320.75-SBI';

      final parsed = BankSmsParser.parse(sms);
      expect(parsed, isNotNull);
      expect(parsed!.direction, 'credit');
      expect(parsed.amount, 2500.0);
      expect(parsed.bankName, 'SBI');
      expect(parsed.accountLast4, '3456');
      expect(parsed.merchantRaw, 'RAHUL SHARMA');
      expect(parsed.rawSmsBalance, 18320.75);
      expect(parsed.rawSmsMasked, contains('XXXXXXX3456'));
      expect(parsed.rawSmsMasked, isNot(contains('123456')));
    });

    test('parses ICICI debit SMS even when merchant clause says credited', () {
      const sms =
          'ICICI Bank Acct XX890 debited for Rs 799.00 on 28-May-26; NETFLIX credited. UPI:412345678904. Call 18002662 for dispute.';

      final parsed = BankSmsParser.parse(sms);
      expect(parsed, isNotNull);
      expect(parsed!.direction, 'debit');
      expect(parsed.amount, 799.0);
      expect(parsed.bankName, 'ICICI');
      expect(parsed.accountLast4, 'X890');
      expect(parsed.merchantRaw, 'NETFLIX');
      expect(parsed.refId, '412345678904');
    });

    test('parses Axis UPI/P2M debit SMS', () {
      const sms =
          'INR 350.00 debited from A/c no. XX4321 on 28-05-2026 12:15:30 IST. Info: UPI/P2M/412345678905/STARBUCKS. Avl Bal: INR 14,200.00 - Axis Bank';

      final parsed = BankSmsParser.parse(sms);
      expect(parsed, isNotNull);
      expect(parsed!.direction, 'debit');
      expect(parsed.amount, 350.0);
      expect(parsed.bankName, 'Axis');
      expect(parsed.accountLast4, '4321');
      expect(parsed.merchantRaw, 'STARBUCKS');
      expect(parsed.refId, '412345678905');
      expect(parsed.rawSmsBalance, 14200.0);
    });

    test('parses generic rupee symbol UPI SMS', () {
      const sms = '₹ 1,500.50 paid to Zepto from A/c *3456. Ref: 112233445566.';

      final parsed = BankSmsParser.parse(
        sms,
        sender: 'VM-KOTAKB',
        receivedAt: DateTime.utc(2026, 5, 28, 10, 30),
      );
      expect(parsed, isNotNull);
      expect(parsed!.direction, 'debit');
      expect(parsed.amount, 1500.5);
      expect(parsed.bankName, 'Kotak');
      expect(parsed.accountLast4, '3456');
      expect(parsed.merchantRaw, 'Zepto');
      expect(parsed.refId, '112233445566');
    });

    test('rejects OTP, promotional, and declined SMS messages', () {
      const otpSms =
          'Your OTP for transaction of Rs. 500.00 on HDFC Bank card 1234 is 482910. Do not share OTP with anyone.';
      const promoSms =
          'Congratulations! Pre-approved loan offer of Rs. 5,00,000 credited in 10 mins. Click here to apply now.';
      const declinedSms =
          'Transaction of Rs. 999.00 on your ICICI card XX1234 was declined due to insufficient balance.';
      const nonTxSms = 'Welcome to Smart-Track-AI! Your account is ready.';

      expect(BankSmsParser.parse(otpSms), isNull);
      expect(BankSmsParser.parse(promoSms), isNull);
      expect(BankSmsParser.parse(declinedSms), isNull);
      expect(BankSmsParser.parse(nonTxSms), isNull);
    });

    test('computes deterministic dedupeKey with refId', () {
      const sms =
          'Your a/c XXXXX52 debited for payee 865xxxxx!ptyes for Rs. 100.00 on 2026-05-28, ref 651xxxxxxx.If not you, report to your bank immediately-IOB.';

      final a = BankSmsParser.parse(sms, userId: 'u42');
      final b = BankSmsParser.parse(sms, userId: 'u42');
      final expected = sha256
          .convert(utf8.encode('u42|651xxxxxxx|100.00|debit'))
          .toString();

      expect(a!.dedupeKey, expected);
      expect(b!.dedupeKey, a.dedupeKey);
      expect(a.computeDedupeKey('u99'), isNot(equals(a.dedupeKey)));
    });

    test('computes deterministic dedupeKey using floorMinute when refId is absent', () {
      const sms = 'Rs. 45.00 debited from A/c XX9999 on 2026-05-28 to Chai Point.';
      final t1 = DateTime.utc(2026, 5, 28, 9, 15, 5);
      final t2 = DateTime.utc(2026, 5, 28, 9, 15, 48);

      final a = BankSmsParser.parse(sms, receivedAt: t1, userId: 'u1');
      final b = BankSmsParser.parse(sms, receivedAt: t2, userId: 'u1');

      expect(a!.refId, isNull);
      expect(a.dedupeKey, b!.dedupeKey);

      final expected = sha256
          .convert(utf8.encode('u1|9999|45.00|debit|2026-05-28T09:15:00.000Z'))
          .toString();
      expect(a.dedupeKey, expected);
    });
  });

  group('LocalQueueService', () {
    setUpAll(() {
      sqfliteFfiInit();
    });

    test('enqueues idempotently and marks synced rows', () async {
      final queue = LocalQueueService(
        databaseFactory: databaseFactoryFfi,
        dbPath: inMemoryDatabasePath,
      );

      const sms =
          'Your a/c XXXXX52 debited for payee 865xxxxx!ptyes for Rs. 100.00 on 2026-05-28, ref 651xxxxxxx.If not you, report to your bank immediately-IOB.';
      final tx = BankSmsParser.parse(sms, userId: 'u1')!;

      await queue.enqueue(tx);
      await queue.enqueue(tx); // duplicate dedupe_key should be ignored

      expect(await queue.pendingCount(), 1);
      final pending = await queue.getPending();
      expect(pending.length, 1);
      expect(pending.first.dedupeKey, tx.dedupeKey);

      await queue.markSynced([tx.dedupeKey]);
      expect(await queue.pendingCount(), 0);
      await queue.close();
    });

    test('BankSmsParser parses IOB credit SMS with payer and generic received SMS', () {
      final iobCredit = BankSmsParser.parse(
        'Your a/c XXXXX52 credited for Rs. 500.00 on 2026-12-05 by payer 987xxxxx@ybl, ref 7711223344.-IOB',
      );
      expect(iobCredit, isNotNull);
      expect(iobCredit!.direction, 'credit');
      expect(iobCredit.amount, 500.0);
      expect(iobCredit.merchantRaw, '987xxxxx@ybl');
      expect(iobCredit.bankName, 'IOB');
      expect(iobCredit.accountLast4, 'XX52');

      final genericReceived = BankSmsParser.parse(
        'Rs. 1,250.00 credited to a/c XX91 on 05-12-26 by rahul@okicici (UPI Ref 88221144).',
      );
      expect(genericReceived, isNotNull);
      expect(genericReceived!.direction, 'credit');
      expect(genericReceived.amount, 1250.0);
      expect(genericReceived.merchantRaw, 'rahul@okicici');
    });
  });
}
