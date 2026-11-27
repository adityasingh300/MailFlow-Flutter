import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/scheduled_email.dart';

class MailService {
  static final Uri _gmailSendEndpoint =
      Uri.parse('https://gmail.googleapis.com/gmail/v1/users/me/messages/send');

  /// Builds an RFC 2822 raw message encoded as URL-safe Base64 for the Gmail API.
  static String buildRawMessage(ScheduledEmail emailConfig) {
    final String toHeader = emailConfig.recipients.join(', ');
    final String encodedSubject =
        '=?utf-8?B?${base64Encode(utf8.encode(emailConfig.subject))}?=';

    final StringBuffer rawEmail = StringBuffer();
    rawEmail.write('From: ${emailConfig.senderEmail}\r\n');
    rawEmail.write('To: $toHeader\r\n');
    rawEmail.write('Subject: $encodedSubject\r\n');
    rawEmail.write('MIME-Version: 1.0\r\n');
    rawEmail.write('Content-Type: text/html; charset="UTF-8"\r\n');
    rawEmail.write('\r\n');
    rawEmail.write(emailConfig.body);

    return base64UrlEncode(utf8.encode(rawEmail.toString()));
  }

  /// Sends an email via the Gmail API using the OAuth2 access token.
  static Future<bool> sendEmail({
    required ScheduledEmail emailConfig,
    required String accessToken,
    http.Client? client,
  }) async {
    final result = await sendEmailWithReason(
      emailConfig: emailConfig,
      accessToken: accessToken,
      client: client,
    );
    return result == 'Success';
  }

  /// Sends an email and returns `'Success'` or a descriptive error message.
  static Future<String> sendEmailWithReason({
    required ScheduledEmail emailConfig,
    required String accessToken,
    http.Client? client,
  }) async {
    if (accessToken.trim().isEmpty) {
      return 'Missing OAuth access token';
    }
    if (emailConfig.recipients.isEmpty ||
        emailConfig.recipients.every((r) => r.trim().isEmpty)) {
      return 'No valid recipient specified';
    }

    final httpClient = client ?? http.Client();
    final shouldCloseClient = client == null;

    try {
      final base64Email = buildRawMessage(emailConfig);

      final response = await httpClient
          .post(
            _gmailSendEndpoint,
            headers: {
              'Authorization': 'Bearer $accessToken',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'raw': base64Email}),
          )
          .timeout(const Duration(seconds: 30));

      if (response.statusCode == 200) {
        return 'Success';
      } else {
        final err = 'Code ${response.statusCode}: ${response.body}';
        debugPrint('MailService send failed: $err');
        return err;
      }
    } catch (e) {
      debugPrint('MailService exception: $e');
      return e.toString();
    } finally {
      if (shouldCloseClient) {
        httpClient.close();
      }
    }
  }
}
