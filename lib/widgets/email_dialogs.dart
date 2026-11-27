import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../config/app_config.dart';
import '../models/scheduled_email.dart';
import '../services/storage_service.dart';
import '../theme/app_theme.dart';
import '../utils/date_time_utils.dart';

/// Displays all extracted/saved contacts with search, copy, delete, and optional pick mode.
class ContactsDialog extends StatefulWidget {
  final List<String> contacts;
  final ValueChanged<String>? onSelect;

  const ContactsDialog({
    super.key,
    required this.contacts,
    this.onSelect,
  });

  @override
  State<ContactsDialog> createState() => _ContactsDialogState();
}

class _ContactsDialogState extends State<ContactsDialog> {
  late List<String> _contacts;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _contacts = List<String>.from(widget.contacts);
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _query.trim().isEmpty
        ? _contacts
        : _contacts
            .where((c) => c.toLowerCase().contains(_query.trim().toLowerCase()))
            .toList();

    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Container(
          padding: const EdgeInsets.all(24),
          height: MediaQuery.of(context).size.height * 0.65,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    widget.onSelect != null ? 'Pick a Contact' : 'Contacts',
                    style: AppTheme.headingStyle(fontSize: 20),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close, color: AppTheme.textMid),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              Text(
                '${_contacts.length} saved contact${_contacts.length == 1 ? '' : 's'}',
                style: AppTheme.bodyStyle(
                  fontSize: 13,
                  color: AppTheme.textLight,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                onChanged: (v) => setState(() => _query = v),
                decoration: const InputDecoration(
                  hintText: 'Search contacts...',
                  prefixIcon: Icon(Icons.search_rounded, size: 18),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              const Divider(color: AppTheme.divider, height: 1),
              Expanded(
                child: filtered.isEmpty
                    ? Center(
                        child: Text(
                          _contacts.isEmpty
                              ? 'No contacts yet.\nExtract a PDF or schedule an email to save contacts.'
                              : 'No matching contacts.',
                          textAlign: TextAlign.center,
                          style: AppTheme.bodyStyle(color: AppTheme.textLight),
                        ),
                      )
                    : ListView.separated(
                        physics: const BouncingScrollPhysics(),
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) =>
                            const Divider(color: AppTheme.divider, height: 1),
                        itemBuilder: (_, i) {
                          final contact = filtered[i];
                          return ListTile(
                            onTap: widget.onSelect != null
                                ? () {
                                    widget.onSelect!(contact);
                                    Navigator.pop(context);
                                  }
                                : null,
                            leading: CircleAvatar(
                              backgroundColor:
                                  AppTheme.primaryBlue.withValues(alpha: 0.08),
                              child: Text(
                                contact.isNotEmpty
                                    ? contact[0].toUpperCase()
                                    : '?',
                                style: const TextStyle(
                                  color: AppTheme.primaryBlue,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            title: Text(
                              contact,
                              style: AppTheme.bodyStyle(fontSize: 14),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(
                                    Icons.copy_rounded,
                                    size: 17,
                                    color: AppTheme.textMid,
                                  ),
                                  tooltip: 'Copy email',
                                  onPressed: () {
                                    Clipboard.setData(
                                        ClipboardData(text: contact));
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text('Copied $contact'),
                                      ),
                                    );
                                  },
                                ),
                                if (widget.onSelect == null)
                                  IconButton(
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      size: 18,
                                      color: AppTheme.errorRed,
                                    ),
                                    tooltip: 'Delete contact',
                                    onPressed: () async {
                                      await StorageService.deleteExtractedEmail(
                                          contact);
                                      setState(() => _contacts.remove(contact));
                                    },
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    ).animate().scale(duration: 250.ms, curve: Curves.easeOutBack).fade();
  }
}

/// Detailed view dialog for an individual [ScheduledEmail].
class EmailDetailsDialog extends StatefulWidget {
  final ScheduledEmail email;
  final Color primaryColor;

  const EmailDetailsDialog({
    super.key,
    required this.email,
    required this.primaryColor,
  });

  @override
  State<EmailDetailsDialog> createState() => _EmailDetailsDialogState();
}

class _EmailDetailsDialogState extends State<EmailDetailsDialog> {
  bool _showBody = false;
  bool _showRawHtml = false;
  bool _showRecipients = false;

  String _htmlToReadablePreview(String html) {
    return html
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n\n')
        .replaceAll(RegExp(r'<li[^>]*>', caseSensitive: false), '• ')
        .replaceAll(RegExp(r'</li>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .trim();
  }

  @override
  Widget build(BuildContext context) {
    final email = widget.email;
    final weekday = DateTimeUtils.getWeekdayString(email.scheduledDate);
    final weekdayText = weekday.isNotEmpty ? ' ($weekday)' : '';

    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Container(
          padding: const EdgeInsets.all(24),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            email.displayTitle,
                            style: AppTheme.headingStyle(fontSize: 20),
                          ),
                          const SizedBox(height: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.primaryBlue.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              email.isMerged ? 'Merged PDF' : email.type,
                              style: AppTheme.bodyStyle(
                                fontSize: 11,
                                color: AppTheme.primaryBlue,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: AppTheme.textMid),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _infoRow(
                    Icons.account_circle_outlined, 'Sender', email.senderEmail),
                if (email.createdAt != null)
                  _infoRow(
                      Icons.add_task_rounded, 'Created On', email.createdAt!),
                _infoRow(Icons.calendar_today_rounded, 'Date',
                    '${email.scheduledDate}$weekdayText'),
                _infoRow(
                    Icons.access_time_rounded, 'Time', email.scheduledTime),
                _infoRow(Icons.info_outline_rounded, 'Status', email.status),
                if (email.type == 'PDF' || email.isMerged)
                  _infoRow(
                    Icons.speed_rounded,
                    'Daily Limit',
                    '${email.dailyLimit > 0 ? email.dailyLimit : AppConfig.defaultPdfDailyBatch} emails / day',
                  ),
                if (email.type == 'Multiple' ||
                    email.type == 'PDF' ||
                    email.isMerged)
                  _infoRow(
                    Icons.timer_outlined,
                    'Delay',
                    email.delayMinutes == 0
                        ? 'No delay'
                        : '${email.delayMinutes} min between emails',
                  ),
                _infoRow(
                  Icons.subject_rounded,
                  'Subject',
                  email.subject.isEmpty ? '(No Subject)' : email.subject,
                ),
                const SizedBox(height: 8),
                GestureDetector(
                  onTap: () => setState(() => _showBody = !_showBody),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: AppTheme.bgSurface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.divider),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.article_outlined,
                            size: 18, color: AppTheme.primaryBlue),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Body',
                            style: AppTheme.headingStyle(
                              fontSize: 14,
                              color: AppTheme.primaryBlue,
                            ),
                          ),
                        ),
                        Icon(
                          _showBody
                              ? Icons.keyboard_arrow_up_rounded
                              : Icons.keyboard_arrow_down_rounded,
                          color: AppTheme.textMid,
                          size: 20,
                        ),
                      ],
                    ),
                  ),
                ),
                if (_showBody) ...[
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () =>
                            setState(() => _showRawHtml = !_showRawHtml),
                        child: Text(_showRawHtml ? 'Show Preview' : 'Show HTML'),
                      ),
                    ],
                  ),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTheme.bgSurface,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: SelectableText(
                      email.body.isEmpty
                          ? '(Empty body)'
                          : (_showRawHtml
                              ? email.body
                              : _htmlToReadablePreview(email.body)),
                      style: AppTheme.bodyStyle(fontSize: 14, height: 1.45),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                GestureDetector(
                  onTap: () =>
                      setState(() => _showRecipients = !_showRecipients),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryBlue.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppTheme.primaryBlue.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.group_rounded,
                            size: 18, color: AppTheme.primaryBlue),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Recipients (${email.recipients.length})',
                            style: AppTheme.headingStyle(
                              fontSize: 14,
                              color: AppTheme.primaryBlue,
                            ),
                          ),
                        ),
                        Icon(
                          _showRecipients
                              ? Icons.keyboard_arrow_up_rounded
                              : Icons.keyboard_arrow_down_rounded,
                          color: AppTheme.primaryBlue,
                          size: 20,
                        ),
                      ],
                    ),
                  ),
                ),
                if (_showRecipients) ...[
                  const SizedBox(height: 8),
                  Container(
                    height: MediaQuery.of(context).size.height * 0.32,
                    decoration: BoxDecoration(
                      color: AppTheme.bgSurface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.divider),
                    ),
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      physics: const BouncingScrollPhysics(),
                      itemCount: email.recipients.length,
                      itemBuilder: (ctx, idx) {
                        final r = email.recipients[idx];
                        final rStatus = email.recipientStatuses[r];
                        IconData icon;
                        Color color;
                        if (rStatus == 'sent' ||
                            (rStatus == null && email.isCompleted)) {
                          icon = Icons.check_circle_rounded;
                          color = AppTheme.successGreen;
                        } else if (rStatus == 'inProcess') {
                          icon = Icons.sync_rounded;
                          color = AppTheme.primaryBlue;
                        } else if (rStatus != null &&
                            rStatus.startsWith('failed')) {
                          icon = Icons.cancel_rounded;
                          color = AppTheme.errorRed;
                        } else {
                          icon = Icons.radio_button_unchecked_rounded;
                          color = AppTheme.textLight;
                        }
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Row(
                            children: [
                              Container(
                                width: 28,
                                height: 28,
                                decoration: BoxDecoration(
                                  color: color.withValues(alpha: 0.1),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(icon, size: 16, color: color),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  r,
                                  style: AppTheme.bodyStyle(
                                      fontSize: 13, height: 1.3),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ).animate().scale(duration: 250.ms, curve: Curves.easeOutBack).fade();
  }

  Widget _infoRow(IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: AppTheme.textLight),
          const SizedBox(width: 16),
          SizedBox(
            width: 76,
            child: Text(
              label,
              style: AppTheme.bodyStyle(
                fontSize: 14,
                color: AppTheme.textLight,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              style: AppTheme.bodyStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
