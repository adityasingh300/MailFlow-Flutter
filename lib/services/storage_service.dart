import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/scheduled_email.dart';
import '../models/template_item.dart';
import '../utils/date_time_utils.dart';
import 'dispatcher.dart';

class StorageService {
  static const String _emailsKey = 'scheduled_emails_history';
  static const String _sendersKey = 'saved_senders';
  static const String _contactsKey = 'saved_contacts';
  static const String _templatesKey = 'saved_templates';
  static const String _simulationModeKey = 'simulation_mode_enabled';

  // ── Scheduled Emails ──────────────────────────────────────────────────

  static Future<void> saveEmail(ScheduledEmail email) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final savedList = prefs.getStringList(_emailsKey) ?? [];
    savedList.add(email.toJson());
    await prefs.setStringList(_emailsKey, savedList);

    BackgroundDispatcher.scheduleExactAlarmForEmail(email);
  }

  static Future<List<ScheduledEmail>> getEmails() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final savedList = prefs.getStringList(_emailsKey) ?? [];
    final parsed = <ScheduledEmail>[];
    for (final jsonStr in savedList) {
      try {
        parsed.add(ScheduledEmail.fromJson(jsonStr));
      } catch (e) {
        debugPrint('StorageService: skipping corrupted email record: $e');
      }
    }
    return parsed.reversed.toList();
  }

  static Future<bool> emailExists(String id) async {
    final emails = await getEmails();
    return emails.any((e) => e.id == id);
  }

  static Future<void> deleteEmail(String id) async {
    final emails = await getEmails();
    emails.removeWhere((email) => email.id == id);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _emailsKey,
      emails.reversed.map((e) => e.toJson()).toList(),
    );
  }

  static Future<void> updateEmail(ScheduledEmail updatedEmail) async {
    final emails = await getEmails();
    final index = emails.indexWhere((e) => e.id == updatedEmail.id);
    if (index != -1) {
      emails[index] = updatedEmail;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _emailsKey,
        emails.reversed.map((e) => e.toJson()).toList(),
      );
      if (updatedEmail.status == 'Scheduled') {
        BackgroundDispatcher.scheduleExactAlarmForEmail(updatedEmail);
      }
    }
  }

  // ── Sender Email Autocomplete Storage ─────────────────────────────────

  static Future<List<String>> getSenderEmails() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_sendersKey) ?? [];
  }

  static Future<void> saveSenderEmail(String email) async {
    final normalized = email.trim();
    if (normalized.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final senders = prefs.getStringList(_sendersKey) ?? [];
    if (!senders.contains(normalized)) {
      senders.add(normalized);
      await prefs.setStringList(_sendersKey, senders);
    }
  }

  static Future<void> removeSenderEmail(String email) async {
    final prefs = await SharedPreferences.getInstance();
    final senders = prefs.getStringList(_sendersKey) ?? [];
    senders.removeWhere((s) => s == email);
    await prefs.setStringList(_sendersKey, senders);
    await removeAccessToken(email);
  }

  // ── Permanent Contacts (PDF Extracted) Storage ────────────────────────

  static Future<List<String>> getExtractedEmails() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_contactsKey) ?? [];
  }

  static Future<void> saveExtractedEmails(List<String> newEmails) async {
    final prefs = await SharedPreferences.getInstance();
    final contacts = (prefs.getStringList(_contactsKey) ?? []).toSet();
    for (final e in newEmails) {
      final clean = e.trim().toLowerCase();
      if (clean.isNotEmpty) contacts.add(clean);
    }
    await prefs.setStringList(_contactsKey, contacts.toList()..sort());
  }

  static Future<void> deleteExtractedEmail(String email) async {
    final prefs = await SharedPreferences.getInstance();
    final contacts = (prefs.getStringList(_contactsKey) ?? []).toList()
      ..removeWhere((c) => c.toLowerCase() == email.trim().toLowerCase());
    await prefs.setStringList(_contactsKey, contacts);
  }

  // ── Templates Storage ─────────────────────────────────────────────────

  static Future<List<TemplateItem>> getTemplates() async {
    final prefs = await SharedPreferences.getInstance();
    final savedList = prefs.getStringList(_templatesKey) ?? [];
    final parsed = <TemplateItem>[];
    for (final jsonStr in savedList) {
      try {
        parsed.add(TemplateItem.fromJson(jsonStr));
      } catch (e) {
        debugPrint('StorageService: skipping corrupted template record: $e');
      }
    }
    return parsed;
  }

  static Future<void> saveTemplate(TemplateItem template) async {
    final prefs = await SharedPreferences.getInstance();
    final savedList = prefs.getStringList(_templatesKey) ?? [];
    savedList.add(template.toJson());
    await prefs.setStringList(_templatesKey, savedList);
  }

  static Future<void> deleteTemplate(String id) async {
    final templates = await getTemplates();
    templates.removeWhere((t) => t.id == id);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _templatesKey,
      templates.map((t) => t.toJson()).toList(),
    );
  }

  static Future<void> updateTemplate(TemplateItem updatedTemplate) async {
    final templates = await getTemplates();
    final index = templates.indexWhere((t) => t.id == updatedTemplate.id);
    if (index != -1) {
      templates[index] = updatedTemplate;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _templatesKey,
        templates.map((t) => t.toJson()).toList(),
      );
    }
  }

  // ── Global Daily Sent Limit Tracking per Sender ───────────────────────

  static Future<Map<String, int>> getAllDailyLimits() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final date = prefs.getString('daily_sent_date');
    final today = DateTimeUtils.todayString();

    if (date != today) {
      await prefs.setString('daily_sent_map', '{}');
      await prefs.setString('daily_sent_date', today);
      return {};
    }

    final mapStr = prefs.getString('daily_sent_map');
    if (mapStr == null || mapStr.isEmpty) return {};

    try {
      final decoded = jsonDecode(mapStr) as Map<String, dynamic>;
      return decoded.map((key, value) => MapEntry(key, (value as num).toInt()));
    } catch (_) {
      return {};
    }
  }

  static Future<int> getDailySentCount(String senderEmail) async {
    final limits = await getAllDailyLimits();
    return limits[senderEmail] ?? 0;
  }

  static Future<void> incrementDailySentCount(String senderEmail) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final limits = await getAllDailyLimits();

    final current = limits[senderEmail] ?? 0;
    limits[senderEmail] = current + 1;

    await prefs.setString('daily_sent_map', jsonEncode(limits));
    await prefs.setString('daily_sent_date', DateTimeUtils.todayString());
  }

  static Future<void> resetDailyLimits() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('daily_sent_map', '{}');
    await prefs.setString('daily_sent_date', DateTimeUtils.todayString());
  }

  // ── OAuth Access Token Storage (per sender) ───────────────────────────

  static Future<void> saveAccessToken(String email, String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('access_token_$email', token);
  }

  static Future<String?> getAccessToken(String email) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return prefs.getString('access_token_$email');
  }

  static Future<void> removeAccessToken(String email) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('access_token_$email');
  }

  // ── Simulation / Sandbox Mode ─────────────────────────────────────────

  static Future<bool> isSimulationMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_simulationModeKey) ?? false;
  }

  static Future<void> setSimulationMode(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_simulationModeKey, enabled);
  }
}
