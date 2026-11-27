import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mailflow/config/app_config.dart';
import 'package:mailflow/models/scheduled_email.dart';
import 'package:mailflow/models/template_item.dart';
import 'package:mailflow/services/dispatcher.dart';
import 'package:mailflow/services/mail_service.dart';
import 'package:mailflow/services/storage_service.dart';
import 'package:mailflow/utils/date_time_utils.dart';
import 'package:mailflow/utils/pdf_parser.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('ScheduledEmail model', () {
    test('serializes and deserializes cleanly', () {
      final email = ScheduledEmail(
        id: '101',
        senderEmail: 'sender@example.com',
        type: 'PDF',
        recipients: ['a@test.com', 'b@test.com'],
        subject: 'Hello',
        body: '<p>World</p>',
        scheduledDate: '25/12/2026',
        scheduledTime: '09:30 AM',
        scheduleName: 'Holiday Blast',
        dailyLimit: 25,
        sentCount: 1,
        delayMinutes: 2,
        recipientStatuses: {'a@test.com': 'sent'},
        isMerged: true,
        mergedSourceIds: ['s1', 's2'],
        mergeContributions: {'s1': 15, 's2': 10},
        mergeSourceNames: {'s1': 'List A', 's2': 'List B'},
      );

      final decoded = ScheduledEmail.fromJson(email.toJson());
      expect(decoded.id, '101');
      expect(decoded.senderEmail, 'sender@example.com');
      expect(decoded.recipients, ['a@test.com', 'b@test.com']);
      expect(decoded.dailyLimit, 25);
      expect(decoded.delayMinutes, 2);
      expect(decoded.isMerged, isTrue);
      expect(decoded.mergeContributions['s1'], 15);
      expect(decoded.displayTitle, 'Holiday Blast');
    });

    test('handles missing/null fields defensively in fromMap', () {
      final email = ScheduledEmail.fromMap({});
      expect(email.id, '');
      expect(email.type, 'Single');
      expect(email.recipients, isEmpty);
      expect(email.status, 'Scheduled');
      expect(email.displayTitle, '(No Subject)');
    });

    test('status helper getters classify statuses accurately', () {
      expect(
        ScheduledEmail(
          id: '1',
          senderEmail: 'a@b.com',
          type: 'Single',
          recipients: ['c@d.com'],
          subject: 'S',
          body: '<p>B</p>',
          scheduledDate: '01/01/2027',
          scheduledTime: '10:00 AM',
          status: 'Failed: 401 unauthorized',
        ).isFailed,
        isTrue,
      );
      expect(
        ScheduledEmail(
          id: '2',
          senderEmail: 'a@b.com',
          type: 'PDF',
          recipients: ['c@d.com'],
          subject: 'S',
          body: '<p>B</p>',
          scheduledDate: '01/01/2027',
          scheduledTime: '10:00 AM',
          status: 'Limit Reached: Day 1 (50/100 sent).',
        ).isLimitReached,
        isTrue,
      );
      expect(
        ScheduledEmail(
          id: '3',
          senderEmail: 'a@b.com',
          type: 'PDF',
          recipients: ['c@d.com'],
          subject: 'S',
          body: '<p>B</p>',
          scheduledDate: '01/01/2027',
          scheduledTime: '10:00 AM',
          status: 'Merge Day 2: 45/100 sent',
        ).isActive,
        isTrue,
      );
    });
  });

  group('TemplateItem model', () {
    test('round-trips JSON and copyWith', () {
      final t = TemplateItem(
        id: 't1',
        name: 'Intro',
        type: 'Subject',
        content: 'Hello there',
      );
      final updated = TemplateItem.fromJson(t.toJson()).copyWith(name: 'Intro 2');
      expect(updated.id, 't1');
      expect(updated.name, 'Intro 2');
      expect(updated.type, 'Subject');
      expect(updated.content, 'Hello there');
    });
  });

  group('DateTimeUtils', () {
    test('validates emails accurately', () {
      expect(DateTimeUtils.isValidEmail('aditya@example.com'), isTrue);
      expect(DateTimeUtils.isValidEmail('user.name+tag@sub.domain.co'), isTrue);
      expect(DateTimeUtils.isValidEmail('invalid-email'), isFalse);
      expect(DateTimeUtils.isValidEmail('a@b'), isFalse);
    });

    test('parses DD/MM/YYYY and rejects invalid calendar dates', () {
      final valid = DateTimeUtils.parseDdMmYyyy('29/02/2024');
      expect(valid, DateTime(2024, 2, 29));
      expect(DateTimeUtils.parseDdMmYyyy('31/02/2026'), isNull);
      expect(DateTimeUtils.parseDdMmYyyy('bad-date'), isNull);
    });

    test('parses 12-hour times including single-digit hours', () {
      expect(
        DateTimeUtils.parseTime12Hour('9:05 AM'),
        (hour: 9, minute: 5),
      );
      expect(
        DateTimeUtils.parseTime12Hour('12:00 AM'),
        (hour: 0, minute: 0),
      );
      expect(
        DateTimeUtils.parseTime12Hour('12:30 PM'),
        (hour: 12, minute: 30),
      );
      expect(
        DateTimeUtils.parseTime12Hour('04:45 PM'),
        (hour: 16, minute: 45),
      );
      expect(DateTimeUtils.parseTime12Hour('00:10 AM'), isNull);
    });

    test('isFutureSchedule checks relative to reference time', () {
      final now = DateTime(2026, 6, 15, 10, 0);
      expect(
        DateTimeUtils.isFutureSchedule('15/06/2026', '10:05 AM', now: now),
        isTrue,
      );
      expect(
        DateTimeUtils.isFutureSchedule('15/06/2026', '09:55 AM', now: now),
        isFalse,
      );
    });
  });

  group('PdfParser', () {
    test('extracts unique lowercased emails from text', () {
      const sample =
          'Reach out to HR@Company.com, dev.team@example.org and hr@company.com.';
      final emails = PdfParser.extractEmailsFromText(sample);
      expect(emails, ['hr@company.com', 'dev.team@example.org']);
    });

    test('handles empty PDF bytes gracefully', () async {
      final emails = await PdfParser.extractEmailsFromPdfBytes(Uint8List(0));
      expect(emails, isEmpty);
    });
  });

  group('MailService', () {
    test('returns error when access token or recipients are missing', () async {
      final email = ScheduledEmail(
        id: 'm1',
        senderEmail: 'sender@gmail.com',
        type: 'Single',
        recipients: ['to@example.com'],
        subject: 'Hi',
        body: '<p>Test</p>',
        scheduledDate: '01/01/2027',
        scheduledTime: '10:00 AM',
      );
      expect(
        await MailService.sendEmailWithReason(
          emailConfig: email,
          accessToken: '',
        ),
        'Missing OAuth access token',
      );
      expect(
        await MailService.sendEmailWithReason(
          emailConfig: email.copyWith(recipients: []),
          accessToken: 'token',
        ),
        'No valid recipient specified',
      );
    });

    test('sends properly formatted Gmail API payload via HTTP client', () async {
      late http.Request captured;
      final mockClient = MockClient((request) async {
        captured = request;
        return http.Response('{"id": "msg_123"}', 200);
      });

      final email = ScheduledEmail(
        id: 'm2',
        senderEmail: 'aditya@gmail.com',
        type: 'Single',
        recipients: ['rec@example.com'],
        subject: 'Hello MailFlow',
        body: '<p>Body</p>',
        scheduledDate: '01/01/2027',
        scheduledTime: '10:00 AM',
      );

      final ok = await MailService.sendEmail(
        emailConfig: email,
        accessToken: 'abc123',
        client: mockClient,
      );
      expect(ok, isTrue);
      expect(captured.headers['Authorization'], 'Bearer abc123');
      final bodyMap = jsonDecode(captured.body) as Map<String, dynamic>;
      final rawDecoded = utf8.decode(base64Url.decode(bodyMap['raw'] as String));
      expect(rawDecoded, contains('From: aditya@gmail.com'));
      expect(rawDecoded, contains('To: rec@example.com'));
      expect(rawDecoded, contains('MIME-Version: 1.0'));
      expect(rawDecoded, contains('<p>Body</p>'));
    });

    test('surfaces non-200 status errors cleanly', () async {
      final mockClient = MockClient(
        (_) async => http.Response('Unauthorized', 401),
      );
      final email = ScheduledEmail(
        id: 'm3',
        senderEmail: 'aditya@gmail.com',
        type: 'Single',
        recipients: ['rec@example.com'],
        subject: 'Test',
        body: '<p>Body</p>',
        scheduledDate: '01/01/2027',
        scheduledTime: '10:00 AM',
      );
      final res = await MailService.sendEmailWithReason(
        emailConfig: email,
        accessToken: 'expired',
        client: mockClient,
      );
      expect(res, contains('Code 401'));
    });
  });

  group('StorageService', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('persists, updates, and deletes scheduled emails', () async {
      final email = ScheduledEmail(
        id: 'e1',
        senderEmail: 'aditya@gmail.com',
        type: 'Single',
        recipients: ['target@example.com'],
        subject: 'Subject 1',
        body: '<p>Body 1</p>',
        scheduledDate: '01/01/2027',
        scheduledTime: '08:00 AM',
      );

      await StorageService.saveEmail(email);
      var list = await StorageService.getEmails();
      expect(list.length, 1);
      expect(list.first.id, 'e1');

      await StorageService.updateEmail(email.copyWith(status: 'Success'));
      list = await StorageService.getEmails();
      expect(list.first.status, 'Success');

      await StorageService.deleteEmail('e1');
      list = await StorageService.getEmails();
      expect(list, isEmpty);
    });

    test('tracks daily counts and simulation mode', () async {
      expect(await StorageService.isSimulationMode(), isFalse);
      await StorageService.setSimulationMode(true);
      expect(await StorageService.isSimulationMode(), isTrue);

      await StorageService.incrementDailySentCount('aditya@gmail.com');
      await StorageService.incrementDailySentCount('aditya@gmail.com');
      expect(await StorageService.getDailySentCount('aditya@gmail.com'), 2);
      expect(AppConfig.dailySenderLimit, 50);

      await StorageService.resetDailyLimits();
      expect(await StorageService.getDailySentCount('aditya@gmail.com'), 0);
    });
  });

  group('BackgroundDispatcher Simulation Mode', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('dispatches due Single email in Simulation Mode without network/OAuth',
        () async {
      await StorageService.setSimulationMode(true);
      final now = DateTime.now();
      // Only run when not weekend or forceWeekend=true so weekend auto-pause doesn't defer it
      final dueTime = now.subtract(const Duration(minutes: 2));
      final parts = DateTimeUtils.format12HourParts(dueTime.hour, dueTime.minute);
      final email = ScheduledEmail(
        id: 'sim_1',
        senderEmail: 'aditya@gmail.com',
        type: 'Single',
        recipients: ['recipient@example.com'],
        subject: 'Sim Test',
        body: '<p>Hello Sim</p>',
        scheduledDate: DateTimeUtils.formatDdMmYyyy(dueTime),
        scheduledTime: '${parts.hhMm} ${parts.isAm ? "AM" : "PM"}',
        forceWeekend: true,
      );

      await StorageService.saveEmail(email);
      await BackgroundDispatcher.checkAndSendEmails();

      final list = await StorageService.getEmails();
      expect(list.first.status, 'Success');
      expect(list.first.sentCount, 1);
      expect(list.first.recipientStatuses['recipient@example.com'], 'sent');
      expect(await StorageService.getDailySentCount('aditya@gmail.com'), 1);
    });
  });
}
