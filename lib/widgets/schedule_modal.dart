import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_sign_in/google_sign_in.dart';
import '../config/app_config.dart';
import '../models/scheduled_email.dart';
import '../models/template_item.dart';
import '../services/dispatcher.dart';
import '../services/storage_service.dart';
import '../theme/app_theme.dart';
import '../utils/date_input_formatter.dart';
import '../utils/date_time_utils.dart';
import '../utils/pdf_parser.dart';
import '../utils/time_input_formatter.dart';
import 'email_dialogs.dart';

// ─────────────────────────────────────────────────────────────────────────────
//  SCHEDULE MODAL (Create / Edit)
// ─────────────────────────────────────────────────────────────────────────────
class ScheduleModal extends StatefulWidget {
  final ScheduledEmail? editEmail;
  const ScheduleModal({super.key, this.editEmail});

  @override
  State<ScheduleModal> createState() => _ScheduleModalState();
}

class _ScheduleModalState extends State<ScheduleModal> {
  late String _sendType;
  final _senderController = TextEditingController();
  final _senderFocusNode = FocusNode();
  List<String> _suggestedSenders = [];
  bool _isAuthenticated = false;
  bool _isAuthenticating = false;
  bool _isSimulationMode = false;

  late final GoogleSignIn _googleSignIn = GoogleSignIn(
    clientId: AppConfig.googleClientId,
    scopes: AppConfig.gmailScopes,
  );

  final _scheduleNameController = TextEditingController();

  List<TemplateItem> _savedSubjects = [];
  List<TemplateItem> _savedBodies = [];
  bool _useSavedFormat = false;
  TemplateItem? _selectedSubject;
  TemplateItem? _selectedBody;

  List<TextEditingController> _emailControllers = [TextEditingController()];
  String? _pdfPath;
  List<String> _pdfEmails = [];

  final _subjectController = TextEditingController();
  final _bodyController = TextEditingController();
  final _dailyLimitController = TextEditingController(
    text: AppConfig.defaultPdfDailyBatch.toString(),
  );
  final _dateController = TextEditingController();
  final _timeController = TextEditingController();
  bool _isAm = true;
  int _delayMinutes = 2;

  String? _senderMsg;
  bool _isSenderErr = false;
  String? _recipientMsg;
  bool _isRecipientErr = false;
  String? _dateMsg;
  bool _isDateErr = false;
  String? _scheduleNameMsg;
  bool _isScheduleNameErr = false;
  String? _subjectMsg;
  bool _isSubjectErr = false;
  String? _bodyMsg;
  bool _isBodyErr = false;
  String? _dailyLimitMsg;
  bool _isDailyLimitErr = false;

  bool _showPdfEmails = false;
  final List<TextEditingController> _pdfEmailControllers = [];
  bool _isPdfEmailEditing = false;
  int _currentSenderUsage = 0;
  bool _dateQuotaFull = false;

  @override
  void initState() {
    super.initState();
    _loadInitialData();
    _senderController.addListener(_onSenderChanged);
    _dateController.addListener(_onSenderChanged);

    if (widget.editEmail != null) {
      final e = widget.editEmail!;
      _sendType = e.type;
      _senderController.text = e.senderEmail;
      _isAuthenticated = true;
      _subjectController.text = e.subject;
      _bodyController.text = e.body;
      _dateController.text = e.scheduledDate;
      _isAm = e.scheduledTime.contains('AM');
      _timeController.text = e.scheduledTime.replaceAll(RegExp(r' AM| PM'), '');
      if (_sendType == 'Single' || _sendType == 'Multiple') {
        _emailControllers = e.recipients.isNotEmpty
            ? e.recipients.map((r) => TextEditingController(text: r)).toList()
            : [TextEditingController()];
      } else if (_sendType == 'PDF') {
        _pdfPath = 'Extracted (${e.recipients.length} emails)';
        _pdfEmails = List<String>.from(e.recipients);
        _dailyLimitController.text = e.dailyLimit > 0
            ? e.dailyLimit.toString()
            : AppConfig.defaultPdfDailyBatch.toString();
      }
      _delayMinutes = e.delayMinutes;
      _scheduleNameController.text = e.scheduleName ?? '';
    } else {
      _sendType = 'Single';
    }
  }

  Future<void> _loadInitialData() async {
    final templates = await StorageService.getTemplates();
    final senders = await StorageService.getSenderEmails();
    final sim = await StorageService.isSimulationMode();
    if (!mounted) return;
    setState(() {
      _savedSubjects = templates.where((t) => t.type == 'Subject').toList();
      _savedBodies = templates.where((t) => t.type == 'Body').toList();
      _suggestedSenders = senders;
      _isSimulationMode = sim;
    });
  }

  void _onSenderChanged() async {
    final email = _senderController.text.trim();
    if (DateTimeUtils.isValidEmail(email)) {
      final sentCount = await StorageService.getDailySentCount(email);
      if (mounted) {
        setState(() {
          _currentSenderUsage = sentCount;
          _dateQuotaFull = sentCount >= AppConfig.dailySenderLimit;
        });
      }
    } else {
      if (mounted) {
        setState(() {
          _currentSenderUsage = 0;
          _dateQuotaFull = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _senderController.removeListener(_onSenderChanged);
    _dateController.removeListener(_onSenderChanged);
    _senderController.dispose();
    _senderFocusNode.dispose();
    _scheduleNameController.dispose();
    for (final c in _emailControllers) {
      c.dispose();
    }
    for (final c in _pdfEmailControllers) {
      c.dispose();
    }
    _subjectController.dispose();
    _bodyController.dispose();
    _dailyLimitController.dispose();
    _dateController.dispose();
    _timeController.dispose();
    super.dispose();
  }

  Future<void> _authenticateWithGoogle(String currentEmail) async {
    final email = currentEmail.trim();
    if (!DateTimeUtils.isValidEmail(email)) {
      _showMsg('sender', 'Please enter a valid Sender Email first.');
      return;
    }

    if (_isSimulationMode) {
      await StorageService.saveAccessToken(email, AppConfig.simulatedToken);
      await StorageService.saveSenderEmail(email);
      if (!mounted) return;
      setState(() {
        _isAuthenticated = true;
        _isAuthenticating = false;
        _senderController.text = email;
      });
      _showMsg('sender', 'Verified $email in Simulation Mode!', isError: false);
      return;
    }

    if (!AppConfig.supportsGoogleSignIn) {
      await _showDesktopOrManualAuthDialog(email);
      return;
    }

    setState(() => _isAuthenticating = true);
    try {
      await _googleSignIn.signOut();
      final account = await _googleSignIn.signIn();
      if (!mounted) return;

      if (account != null) {
        final auth = await account.authentication;
        final token = auth.accessToken;
        if (token != null && token.isNotEmpty) {
          await StorageService.saveAccessToken(account.email, token);
          await StorageService.saveSenderEmail(account.email);
          BackgroundDispatcher.registerSignedInAccount(account);
          if (!mounted) return;
          setState(() {
            _isAuthenticated = true;
            _isAuthenticating = false;
            _senderController.text = account.email;
          });
          _showMsg('sender', 'Authenticated as ${account.email}!',
              isError: false);
        } else {
          setState(() => _isAuthenticating = false);
          _showMsg(
            'sender',
            'Google Sign-In did not return a Gmail access token.',
          );
        }
      } else {
        setState(() => _isAuthenticating = false);
        _showMsg('sender', 'Google Sign-In was cancelled.');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isAuthenticating = false);
      _showMsg(
        'sender',
        'Google Sign-In failed ($e). Try Simulation Mode or manual token.',
      );
      await _showDesktopOrManualAuthDialog(email);
    }
  }

  Future<void> _showDesktopOrManualAuthDialog(String email) async {
    final tokenController = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        backgroundColor: Colors.white,
        title: Text('Authenticate Sender',
            style: AppTheme.headingStyle(fontSize: 18)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Native Google OAuth popup is unavailable on this platform or configuration. Choose how to proceed for $email:',
                style: AppTheme.bodyStyle(
                  fontSize: 13,
                  color: AppTheme.textMid,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: tokenController,
                decoration: const InputDecoration(
                  labelText: 'Gmail OAuth2 Access Token (Optional)',
                  hintText: 'ya29....',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel',
                style: TextStyle(color: AppTheme.textMid)),
          ),
          OutlinedButton(
            onPressed: () async {
              await StorageService.setSimulationMode(true);
              await StorageService.saveAccessToken(
                  email, AppConfig.simulatedToken);
              await StorageService.saveSenderEmail(email);
              if (ctx.mounted) Navigator.pop(ctx);
              if (!mounted) return;
              setState(() {
                _isSimulationMode = true;
                _isAuthenticated = true;
                _senderController.text = email;
              });
              _showMsg('sender', 'Simulation Mode enabled for $email!',
                  isError: false);
            },
            child: const Text('Use Simulation Mode'),
          ),
          ElevatedButton(
            onPressed: () async {
              final token = tokenController.text.trim();
              if (token.isEmpty) return;
              await StorageService.saveAccessToken(email, token);
              await StorageService.saveSenderEmail(email);
              if (ctx.mounted) Navigator.pop(ctx);
              if (!mounted) return;
              setState(() {
                _isAuthenticated = true;
                _senderController.text = email;
              });
              _showMsg('sender', 'OAuth token saved for $email!',
                  isError: false);
            },
            child: const Text('Save Token'),
          ),
        ],
      ),
    );
    tokenController.dispose();
  }

  Future<void> _pickPdf() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
      withData: true,
    );
    if (result == null) return;

    final file = result.files.single;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      _showMsg('recipient', 'Unable to read PDF bytes.');
      return;
    }

    final emails = await PdfParser.extractEmailsFromPdfBytes(bytes);
    for (final c in _pdfEmailControllers) {
      c.dispose();
    }
    _pdfEmailControllers.clear();
    for (final e in emails) {
      _pdfEmailControllers.add(TextEditingController(text: e));
    }

    if (!mounted) return;
    setState(() {
      _pdfPath = file.name;
      _pdfEmails = emails;
      _showPdfEmails = true;
    });
    if (emails.isNotEmpty) {
      await StorageService.saveExtractedEmails(emails);
    } else {
      _showMsg('recipient', 'No email addresses found inside ${file.name}.');
    }
  }

  Future<void> _pickContactForRecipient(int index) async {
    final contacts = await StorageService.getExtractedEmails();
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (_) => ContactsDialog(
        contacts: contacts,
        onSelect: (selected) {
          setState(() {
            _emailControllers[index].text = selected;
          });
        },
      ),
    );
  }

  Future<void> _pickDateFromCalendar() async {
    final now = DateTime.now();
    final initial = DateTimeUtils.parseDdMmYyyy(_dateController.text) ?? now;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(now) ? now : initial,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 5),
    );
    if (picked != null && mounted) {
      setState(() {
        _dateController.text = DateTimeUtils.formatDdMmYyyy(picked);
      });
    }
  }

  Future<void> _pickTimeFromClock() async {
    final parsed = DateTimeUtils.parseTime12Hour(
      '${_timeController.text} ${_isAm ? "AM" : "PM"}',
    );
    final initial = parsed != null
        ? TimeOfDay(hour: parsed.hour, minute: parsed.minute)
        : TimeOfDay.now();
    final picked = await showTimePicker(
      context: context,
      initialTime: initial,
    );
    if (picked != null && mounted) {
      final parts = DateTimeUtils.format12HourParts(picked.hour, picked.minute);
      setState(() {
        _timeController.text = parts.hhMm;
        _isAm = parts.isAm;
      });
    }
  }

  void _showMsg(String field, String msg, {bool isError = true}) {
    if (!mounted) return;
    setState(() {
      if (field == 'sender') {
        _senderMsg = msg;
        _isSenderErr = isError;
      } else if (field == 'recipient') {
        _recipientMsg = msg;
        _isRecipientErr = isError;
      } else if (field == 'date') {
        _dateMsg = msg;
        _isDateErr = isError;
      } else if (field == 'scheduleName') {
        _scheduleNameMsg = msg;
        _isScheduleNameErr = isError;
      } else if (field == 'subject') {
        _subjectMsg = msg;
        _isSubjectErr = isError;
      } else if (field == 'body') {
        _bodyMsg = msg;
        _isBodyErr = isError;
      }
    });
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() {
          if (field == 'sender' && _senderMsg == msg) _senderMsg = null;
          if (field == 'recipient' && _recipientMsg == msg) {
            _recipientMsg = null;
          }
          if (field == 'date' && _dateMsg == msg) _dateMsg = null;
          if (field == 'scheduleName' && _scheduleNameMsg == msg) {
            _scheduleNameMsg = null;
          }
          if (field == 'subject' && _subjectMsg == msg) _subjectMsg = null;
          if (field == 'body' && _bodyMsg == msg) _bodyMsg = null;
        });
      }
    });
  }

  Widget _buildFieldMsg(String? msg, bool isError) {
    if (msg == null) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isError
            ? AppTheme.errorRed.withValues(alpha: 0.1)
            : AppTheme.successGreen.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isError
              ? AppTheme.errorRed.withValues(alpha: 0.3)
              : AppTheme.successGreen.withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        children: [
          Icon(
            isError
                ? Icons.error_outline_rounded
                : Icons.check_circle_outline_rounded,
            color: isError ? AppTheme.errorRed : AppTheme.successGreen,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              msg,
              style: AppTheme.bodyStyle(
                color: isError ? AppTheme.errorRed : AppTheme.successGreen,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    ).animate().fade().slideY(begin: -0.2, end: 0);
  }

  Future<void> _submit() async {
    final sender = _senderController.text.trim();
    if (!DateTimeUtils.isValidEmail(sender) || !_isAuthenticated) {
      _showMsg('sender', 'Authenticate a valid sender email first.');
      return;
    }

    final timeStr = '${_timeController.text.trim()} ${_isAm ? "AM" : "PM"}';
    if (!DateTimeUtils.isFutureSchedule(_dateController.text.trim(), timeStr)) {
      _showMsg('date', 'Enter a valid future date and time.');
      return;
    }

    if (_currentSenderUsage >= AppConfig.dailySenderLimit) {
      _showMsg(
        'sender',
        'Daily quota full for today! $_currentSenderUsage/${AppConfig.dailySenderLimit} already sent.',
      );
      return;
    }

    List<String> recipients = [];
    if (_sendType == 'PDF') {
      if (_isPdfEmailEditing) {
        _pdfEmails = _pdfEmailControllers
            .map((c) => c.text.trim())
            .where((e) => e.isNotEmpty)
            .toList();
      }
      if (_pdfEmails.isEmpty) {
        _showMsg('recipient', 'No emails extracted from PDF.');
        return;
      }
      recipients = _pdfEmails.toSet().toList();
    } else {
      for (final c in _emailControllers) {
        final e = c.text.trim();
        if (e.isNotEmpty) {
          if (!DateTimeUtils.isValidEmail(e)) {
            _showMsg('recipient', 'Invalid email: $e');
            return;
          }
          recipients.add(e);
        }
      }
      recipients = recipients.toSet().toList();
      if (recipients.isEmpty) {
        _showMsg('recipient', 'Add at least one recipient.');
        return;
      }
    }

    if (_sendType == 'Multiple' || _sendType == 'PDF') {
      if (_scheduleNameController.text.trim().isEmpty) {
        _showMsg('scheduleName', 'Please provide a schedule name.');
        return;
      }
    }

    if (_sendType == 'PDF') {
      final inputLimit = int.tryParse(_dailyLimitController.text.trim()) ?? 0;
      if (inputLimit <= 0 || inputLimit > AppConfig.dailySenderLimit) {
        setState(() {
          _dailyLimitMsg =
              'Enter a daily limit between 1 and ${AppConfig.dailySenderLimit}.';
          _isDailyLimitErr = true;
        });
        Future.delayed(const Duration(seconds: 3), () {
          if (mounted) {
            setState(() {
              _dailyLimitMsg = null;
              _isDailyLimitErr = false;
            });
          }
        });
        return;
      }
    }

    if (!_useSavedFormat) {
      if (_subjectController.text.trim().isEmpty) {
        _showMsg('subject', 'Subject cannot be empty.');
        return;
      }
      if (_bodyController.text.trim().isEmpty) {
        _showMsg('body', 'Body cannot be empty.');
        return;
      }
      if (!RegExp(r'<[a-zA-Z][^>]*>').hasMatch(_bodyController.text)) {
        _showMsg(
          'body',
          'Body must contain HTML tags (e.g. <p>, <b>, <br>) or tap "Auto-format HTML".',
        );
        return;
      }
    } else {
      if (_selectedSubject == null) {
        _showMsg('subject', 'Please select a saved subject.');
        return;
      }
      if (_selectedBody == null) {
        _showMsg('body', 'Please select a saved body.');
        return;
      }
    }

    await StorageService.saveExtractedEmails(recipients);

    final dailyLimit = _sendType == 'PDF'
        ? (int.tryParse(_dailyLimitController.text.trim()) ??
            AppConfig.defaultPdfDailyBatch)
        : 0;
    final newEmail = ScheduledEmail(
      id: widget.editEmail?.id ??
          DateTime.now().millisecondsSinceEpoch.toString(),
      senderEmail: sender,
      type: _sendType,
      recipients: recipients,
      subject: _useSavedFormat
          ? (_selectedSubject?.content ?? '')
          : _subjectController.text,
      body: _useSavedFormat
          ? (_selectedBody?.content ?? '')
          : _bodyController.text,
      scheduledDate: _dateController.text.trim(),
      scheduledTime: timeStr,
      scheduleName: _scheduleNameController.text.trim(),
      dailyLimit: dailyLimit,
      sentCount: widget.editEmail?.sentCount ?? 0,
      lastSentDate: widget.editEmail?.lastSentDate,
      delayMinutes: _sendType == 'Single' ? 0 : _delayMinutes,
      createdAt: widget.editEmail?.createdAt ?? DateTimeUtils.todayString(),
    );

    if (_sendType == 'PDF' && widget.editEmail == null) {
      final conflict = await _checkPdfConflict(newEmail);
      if (conflict != null && mounted) {
        _showConflictDialog(newEmail, conflict);
        return;
      }
    }

    if (widget.editEmail != null) {
      await StorageService.updateEmail(newEmail);
    } else {
      await StorageService.saveEmail(newEmail);
    }
    if (mounted) Navigator.pop(context);
  }

  Future<ScheduledEmail?> _checkPdfConflict(ScheduledEmail newPdf) async {
    final allEmails = await StorageService.getEmails();
    final startDate = DateTimeUtils.parseDdMmYyyy(newPdf.scheduledDate);
    if (startDate == null) return null;
    final dailyLimit = newPdf.dailyLimit > 0
        ? newPdf.dailyLimit
        : AppConfig.defaultPdfDailyBatch;
    final totalDays = (newPdf.recipients.length / dailyLimit).ceil();

    for (int d = 1; d < totalDays; d++) {
      final checkDate = startDate.add(Duration(days: d));
      final normalizedCheck =
          DateTime(checkDate.year, checkDate.month, checkDate.day);

      for (final e in allEmails) {
        if (e.senderEmail != newPdf.senderEmail) continue;
        if (e.isCompleted || e.isFailed || e.isPaused) continue;
        if (e.type != 'PDF' && !e.isMerged) continue;
        if (e.id == newPdf.id) continue;

        final eStart = DateTimeUtils.parseDdMmYyyy(e.scheduledDate);
        if (eStart == null) continue;
        final eDailyLimit = e.dailyLimit > 0
            ? e.dailyLimit
            : AppConfig.defaultPdfDailyBatch;
        final eTotalDays = (e.recipients.length / eDailyLimit).ceil();
        final eEnd = eStart.add(Duration(days: eTotalDays - 1));

        final normalizedStart = DateTime(eStart.year, eStart.month, eStart.day);
        final normalizedEnd = DateTime(eEnd.year, eEnd.month, eEnd.day);

        if (!normalizedCheck.isBefore(normalizedStart) &&
            !normalizedCheck.isAfter(normalizedEnd)) {
          return e;
        }
      }
    }
    return null;
  }

  void _showConflictDialog(
    ScheduledEmail newPdf,
    ScheduledEmail conflictingPdf,
  ) {
    final conflictName = conflictingPdf.displayTitle;
    final newName = newPdf.scheduleName?.isNotEmpty == true
        ? newPdf.scheduleName!
        : 'New PDF';

    final remainingA = conflictingPdf.recipients.length - conflictingPdf.sentCount;
    final remainingB = newPdf.recipients.length;
    final total = remainingA + remainingB;
    final dailyLimit = newPdf.dailyLimit > 0
        ? newPdf.dailyLimit
        : AppConfig.defaultPdfDailyBatch;
    final allocA = total > 0
        ? (dailyLimit * remainingA / total).floor()
        : dailyLimit ~/ 2;
    final allocB = dailyLimit - allocA;

    final eStart = DateTimeUtils.parseDdMmYyyy(conflictingPdf.scheduledDate);
    final eDailyLimit = conflictingPdf.dailyLimit > 0
        ? conflictingPdf.dailyLimit
        : AppConfig.defaultPdfDailyBatch;
    final eTotalDays = eStart != null
        ? ((conflictingPdf.recipients.length - conflictingPdf.sentCount) /
                eDailyLimit)
            .ceil()
        : 0;
    final queueStartDate = eStart?.add(Duration(days: eTotalDays));
    final queueDateStr = queueStartDate != null
        ? DateTimeUtils.formatDdMmYyyy(queueStartDate)
        : 'After completion';

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        backgroundColor: Colors.white,
        title: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppTheme.warningAmber.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.warning_amber_rounded,
                color: AppTheme.warningAmber,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Schedule Conflict',
                style: AppTheme.headingStyle(fontSize: 18),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.errorRed.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AppTheme.errorRed.withValues(alpha: 0.2),
                ),
              ),
              child: Text(
                '"$conflictName" already occupies future dates for ${newPdf.senderEmail}. How would you like to handle "$newName"?',
                style: AppTheme.bodyStyle(fontSize: 13),
              ),
            ),
            const SizedBox(height: 16),
            ConflictOption(
              icon: Icons.schedule_rounded,
              color: AppTheme.primaryBlue,
              title: 'Queue After',
              subtitle:
                  '"$newName" will start on $queueDateStr\nafter "$conflictName" finishes.',
              onTap: () async {
                Navigator.pop(ctx);
                final queued = newPdf.copyWith(
                  queuedAfter: conflictingPdf.id,
                  scheduledDate: queueDateStr,
                );
                await StorageService.saveEmail(queued);
                if (mounted) Navigator.pop(context);
              },
            ),
            const SizedBox(height: 10),
            ConflictOption(
              icon: Icons.merge_rounded,
              color: AppTheme.successGreen,
              title: 'Merge PDFs',
              subtitle:
                  'Send together: $allocA/day from "$conflictName"\n+ $allocB/day from "$newName" (proportional split)',
              onTap: () async {
                Navigator.pop(ctx);
                await _saveMergedSchedule(
                  newPdf,
                  conflictingPdf,
                  allocA,
                  allocB,
                );
                if (mounted) Navigator.pop(context);
              },
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel',
                style: TextStyle(color: AppTheme.textMid)),
          ),
        ],
      ),
    );
  }

  Future<void> _saveMergedSchedule(
    ScheduledEmail newPdf,
    ScheduledEmail existingPdf,
    int allocExisting,
    int allocNew,
  ) async {
    final existingName = existingPdf.displayTitle;
    final newName = newPdf.scheduleName?.isNotEmpty == true
        ? newPdf.scheduleName!
        : 'PDF-B';
    final dailyLimit = newPdf.dailyLimit > 0
        ? newPdf.dailyLimit
        : AppConfig.defaultPdfDailyBatch;

    final existingRemaining =
        existingPdf.recipients.skip(existingPdf.sentCount).toList();
    final allRecipients = {...existingRemaining, ...newPdf.recipients}.toList();

    final merged = ScheduledEmail(
      id: 'merged_${DateTime.now().millisecondsSinceEpoch}',
      senderEmail: newPdf.senderEmail,
      type: 'PDF',
      recipients: allRecipients,
      subject: newPdf.subject,
      body: newPdf.body,
      scheduledDate: existingPdf.scheduledDate,
      scheduledTime: existingPdf.scheduledTime,
      scheduleName: 'Merge: $existingName + $newName',
      dailyLimit: dailyLimit,
      sentCount: existingPdf.sentCount,
      lastSentDate: existingPdf.lastSentDate,
      delayMinutes: newPdf.delayMinutes,
      createdAt: DateTimeUtils.todayString(),
      isMerged: true,
      mergedSourceIds: [existingPdf.id, newPdf.id],
      mergeContributions: {
        existingPdf.id: allocExisting,
        newPdf.id: allocNew,
      },
      mergeSourceNames: {
        existingPdf.id: existingName,
        newPdf.id: newName,
      },
    );

    await StorageService.deleteEmail(existingPdf.id);
    await StorageService.deleteEmail(newPdf.id);
    await StorageService.saveEmail(merged);
  }

  @override
  Widget build(BuildContext context) {
    final todayStr = DateTimeUtils.todayString();
    final headerTitle = widget.editEmail != null
        ? 'Edit Schedule'
        : 'New Schedule  $todayStr (${DateTimeUtils.getWeekdayString(todayStr)})';

    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      behavior: HitTestBehavior.opaque,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
            ),
            padding:
                EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppTheme.divider,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                headerTitle,
                                style: AppTheme.headingStyle(
                                  fontSize: widget.editEmail != null ? 22 : 16,
                                ),
                              ),
                            ),
                            GestureDetector(
                              onTap: () => Navigator.pop(context),
                              child: Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  color: AppTheme.bgSurface,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Icon(
                                  Icons.close,
                                  size: 18,
                                  color: AppTheme.textMid,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),

                        // Section 1: Schedule Name
                        const _SectionHeader(
                          title: '1  Schedule Name',
                          icon: Icons.label_outline,
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _scheduleNameController,
                          decoration: const InputDecoration(
                            hintText: 'My Weekly Update Blast',
                            prefixIcon: Icon(Icons.label_outline, size: 18),
                          ),
                        ).animate().fade().slideY(),
                        _buildFieldMsg(_scheduleNameMsg, _isScheduleNameErr),
                        const SizedBox(height: 24),

                        // Section 2: Sender Account
                        const _SectionHeader(
                          title: '2  Sender Account',
                          icon: Icons.account_circle_rounded,
                        ),
                        const SizedBox(height: 10),
                        RawAutocomplete<String>(
                          textEditingController: _senderController,
                          focusNode: _senderFocusNode,
                          optionsBuilder: (v) => v.text.isEmpty
                              ? const Iterable<String>.empty()
                              : _suggestedSenders.where(
                                  (s) => s
                                      .toLowerCase()
                                      .contains(v.text.toLowerCase()),
                                ),
                          onSelected: (s) =>
                              setState(() => _senderController.text = s),
                          optionsViewBuilder: (ctx2, onSelected, options) {
                            return Align(
                              alignment: Alignment.topLeft,
                              child: Material(
                                color: Colors.transparent,
                                child: Container(
                                  width: MediaQuery.of(ctx2).size.width
                                      .clamp(240, 680) -
                                      40,
                                  constraints:
                                      const BoxConstraints(maxHeight: 220),
                                  margin: const EdgeInsets.only(top: 4),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(16),
                                    boxShadow: [
                                      BoxShadow(
                                        color: AppTheme.primaryBlue
                                            .withValues(alpha: 0.15),
                                        blurRadius: 20,
                                        offset: const Offset(0, 8),
                                      ),
                                    ],
                                    border: Border.all(
                                      color: AppTheme.primaryBlue
                                          .withValues(alpha: 0.2),
                                    ),
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(16),
                                    child: ListView.separated(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 8),
                                      shrinkWrap: true,
                                      itemCount: options.length,
                                      separatorBuilder: (_, __) => const Divider(
                                          height: 1, color: AppTheme.divider),
                                      itemBuilder: (ctx3, index) {
                                        final option = options.elementAt(index);
                                        return InkWell(
                                          onTap: () => onSelected(option),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 16, vertical: 14),
                                            child: Row(
                                              children: [
                                                CircleAvatar(
                                                  radius: 15,
                                                  backgroundColor:
                                                      AppTheme.primaryBlue,
                                                  child: Text(
                                                    option.isNotEmpty
                                                        ? option[0]
                                                            .toUpperCase()
                                                        : '?',
                                                    style: const TextStyle(
                                                      color: Colors.white,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      fontSize: 13,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 12),
                                                Expanded(
                                                  child: Text(
                                                    option,
                                                    style: AppTheme.bodyStyle(
                                                        fontWeight:
                                                            FontWeight.w500),
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                const Icon(
                                                  Icons.north_west_rounded,
                                                  size: 14,
                                                  color: AppTheme.textLight,
                                                ),
                                              ],
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ),
                              ).animate().fade(duration: 200.ms),
                            );
                          },
                          fieldViewBuilder: (ctx, ctrl, focus, onSubmit) {
                            return TextField(
                              controller: ctrl,
                              focusNode: focus,
                              enabled: !_isAuthenticated,
                              keyboardType: TextInputType.emailAddress,
                              decoration: InputDecoration(
                                hintText: 'your@gmail.com',
                                prefixIcon:
                                    const Icon(Icons.alternate_email, size: 18),
                                suffixIcon: _isAuthenticated
                                    ? Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.verified_rounded,
                                            color: AppTheme.successGreen,
                                          ),
                                          IconButton(
                                            icon: const Icon(
                                              Icons.swap_horiz_rounded,
                                              color: AppTheme.primaryBlue,
                                            ),
                                            tooltip: 'Change account',
                                            onPressed: () => setState(
                                              () => _isAuthenticated = false,
                                            ),
                                          ),
                                        ],
                                      )
                                    : null,
                              ),
                            );
                          },
                        ),
                        if (!_isAuthenticated) ...[
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            height: 48,
                            child: OutlinedButton(
                              onPressed: _isAuthenticating
                                  ? null
                                  : () => _authenticateWithGoogle(
                                        _senderController.text,
                                      ),
                              child: _isAuthenticating
                                  ? const Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2),
                                        ),
                                        SizedBox(width: 10),
                                        Text('Authenticating...'),
                                      ],
                                    )
                                  : Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Icon(
                                          _isSimulationMode
                                              ? Icons.science_outlined
                                              : Icons.security_rounded,
                                          size: 18,
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          _isSimulationMode
                                              ? 'Verify Sender (Simulation Mode)'
                                              : 'Authenticate with Google',
                                        ),
                                      ],
                                    ),
                            ),
                          ),
                        ],
                        _buildFieldMsg(_senderMsg, _isSenderErr),
                        if (_isAuthenticated &&
                            DateTimeUtils.isValidEmail(_senderController.text) &&
                            _dateController.text.length == 10) ...[
                          const SizedBox(height: 10),
                          _buildQuotaBanner(),
                        ],
                        const SizedBox(height: 24),

                        // Section 3: Recipients
                        const _SectionHeader(
                          title: '3  Recipients',
                          icon: Icons.group_rounded,
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: ['Single', 'Multiple', 'PDF'].map((type) {
                            final sel = _sendType == type;
                            return Expanded(
                              child: GestureDetector(
                                onTap: () => setState(() => _sendType = type),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 250),
                                  margin: const EdgeInsets.only(right: 8),
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 10),
                                  decoration: BoxDecoration(
                                    color: sel
                                        ? AppTheme.primaryBlue
                                        : AppTheme.bgSurface,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: sel
                                          ? AppTheme.primaryBlue
                                          : AppTheme.divider,
                                    ),
                                  ),
                                  child: Center(
                                    child: Text(
                                      type,
                                      style: AppTheme.bodyStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: sel
                                            ? Colors.white
                                            : AppTheme.textMid,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 14),
                        if (_sendType == 'Single' || _sendType == 'Multiple')
                          ...List.generate(
                            _emailControllers.length,
                            (i) => Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: TextField(
                                controller: _emailControllers[i],
                                keyboardType: TextInputType.emailAddress,
                                decoration: InputDecoration(
                                  hintText: 'Recipient ${i + 1} email',
                                  prefixIcon: const Icon(Icons.email_outlined,
                                      size: 18),
                                  suffixIcon: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        icon: const Icon(
                                          Icons.contacts_outlined,
                                          size: 18,
                                          color: AppTheme.primaryBlue,
                                        ),
                                        tooltip: 'Pick from saved contacts',
                                        onPressed: () =>
                                            _pickContactForRecipient(i),
                                      ),
                                      if (_sendType == 'Multiple' &&
                                          _emailControllers.length > 1)
                                        IconButton(
                                          icon: const Icon(
                                            Icons.remove_circle_outline,
                                            color: AppTheme.errorRed,
                                            size: 18,
                                          ),
                                          onPressed: () => setState(() {
                                            final removed =
                                                _emailControllers.removeAt(i);
                                            removed.dispose();
                                          }),
                                        ),
                                    ],
                                  ),
                                ),
                              ).animate().fade().slideY(),
                            ),
                          ),
                        if (_sendType == 'Multiple')
                          TextButton.icon(
                            onPressed: () => setState(() {
                              _emailControllers.add(TextEditingController());
                            }),
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: const Text('Add Recipient'),
                          ),
                        if (_sendType == 'PDF') _buildPdfSection(),
                        _buildFieldMsg(_recipientMsg, _isRecipientErr),
                        if (_sendType == 'PDF') ...[
                          const SizedBox(height: 10),
                          TextField(
                            controller: _dailyLimitController,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: 'Emails per day',
                              hintText: '${AppConfig.defaultPdfDailyBatch}',
                              prefixIcon:
                                  const Icon(Icons.speed_rounded, size: 18),
                              helperText:
                                  'Max ${AppConfig.dailySenderLimit}/day. Campaign sends this many each day.',
                            ),
                          ),
                          _buildFieldMsg(_dailyLimitMsg, _isDailyLimitErr),
                        ],
                        if (_sendType == 'Multiple' || _sendType == 'PDF')
                          _buildDelaySelector(),
                        const SizedBox(height: 24),

                        // Section 4: Email Content
                        const _SectionHeader(
                          title: '4  Email Content',
                          icon: Icons.edit_note_rounded,
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: GestureDetector(
                                onTap: () {
                                  FocusManager.instance.primaryFocus?.unfocus();
                                  setState(() => _useSavedFormat = false);
                                },
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 250),
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 10),
                                  decoration: BoxDecoration(
                                    color: !_useSavedFormat
                                        ? AppTheme.primaryBlue
                                        : AppTheme.bgSurface,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: !_useSavedFormat
                                          ? AppTheme.primaryBlue
                                          : AppTheme.divider,
                                    ),
                                  ),
                                  child: Center(
                                    child: Text(
                                      'Make New',
                                      style: AppTheme.bodyStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: !_useSavedFormat
                                            ? Colors.white
                                            : AppTheme.textMid,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: GestureDetector(
                                onTap: () {
                                  FocusManager.instance.primaryFocus?.unfocus();
                                  setState(() => _useSavedFormat = true);
                                },
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 250),
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 10),
                                  decoration: BoxDecoration(
                                    color: _useSavedFormat
                                        ? AppTheme.primaryBlue
                                        : AppTheme.bgSurface,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: _useSavedFormat
                                          ? AppTheme.primaryBlue
                                          : AppTheme.divider,
                                    ),
                                  ),
                                  child: Center(
                                    child: Text(
                                      'Use Saved',
                                      style: AppTheme.bodyStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: _useSavedFormat
                                            ? Colors.white
                                            : AppTheme.textMid,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        if (!_useSavedFormat) ...[
                          TextField(
                            controller: _subjectController,
                            minLines: 2,
                            maxLines: 5,
                            decoration: const InputDecoration(
                              hintText: 'Subject line',
                              prefixIcon:
                                  Icon(Icons.subject_rounded, size: 18),
                            ),
                          ),
                          _buildFieldMsg(_subjectMsg, _isSubjectErr),
                          const SizedBox(height: 10),
                          TextField(
                            controller: _bodyController,
                            minLines: 6,
                            maxLines: 12,
                            decoration: const InputDecoration(
                              hintText:
                                  'Write your HTML email body here... (e.g. <p>Hello</p>)',
                              alignLabelWithHint: true,
                              contentPadding: EdgeInsets.all(16),
                            ),
                          ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              onPressed: () {
                                final raw = _bodyController.text.trim();
                                if (raw.isEmpty) return;
                                if (!RegExp(r'<[a-zA-Z][^>]*>').hasMatch(raw)) {
                                  _bodyController.text = raw
                                      .split('\n\n')
                                      .map(
                                        (p) =>
                                            '<p>${p.replaceAll('\n', '<br>')}</p>',
                                      )
                                      .join('');
                                }
                              },
                              icon: const Icon(Icons.auto_fix_high_rounded,
                                  size: 16),
                              label: const Text('Auto-format HTML'),
                            ),
                          ),
                          _buildFieldMsg(_bodyMsg, _isBodyErr),
                        ] else ...[
                          AnimatedDropdownPicker(
                            icon: Icons.subject_rounded,
                            hint: 'Select Subject',
                            items: _savedSubjects,
                            selected: _selectedSubject,
                            onSelected: (v) =>
                                setState(() => _selectedSubject = v),
                          ),
                          _buildFieldMsg(_subjectMsg, _isSubjectErr),
                          const SizedBox(height: 10),
                          AnimatedDropdownPicker(
                            icon: Icons.edit_note_rounded,
                            hint: 'Select Body',
                            items: _savedBodies,
                            selected: _selectedBody,
                            onSelected: (v) =>
                                setState(() => _selectedBody = v),
                          ),
                          _buildFieldMsg(_bodyMsg, _isBodyErr),
                        ],
                        const SizedBox(height: 24),

                        // Section 5: Schedule Date & Time
                        const _SectionHeader(
                          title: '5  Schedule Date & Time',
                          icon: Icons.schedule_rounded,
                        ),
                        const SizedBox(height: 10),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: ValueListenableBuilder<TextEditingValue>(
                                valueListenable: _dateController,
                                builder: (context, value, child) {
                                  final weekdayStr =
                                      DateTimeUtils.getWeekdayString(value.text);
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      TextField(
                                        controller: _dateController,
                                        keyboardType: TextInputType.number,
                                        inputFormatters: [DateInputFormatter()],
                                        decoration: InputDecoration(
                                          hintText: 'DD/MM/YYYY',
                                          prefixIcon: const Icon(
                                            Icons.calendar_today_rounded,
                                            size: 18,
                                          ),
                                          suffixIcon: IconButton(
                                            icon: const Icon(
                                              Icons.event_rounded,
                                              size: 18,
                                              color: AppTheme.primaryBlue,
                                            ),
                                            tooltip: 'Pick date',
                                            onPressed: _pickDateFromCalendar,
                                          ),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.only(
                                            top: 4, left: 4, right: 4),
                                        child: Row(
                                          children: [
                                            if (weekdayStr.isNotEmpty)
                                              Text(
                                                weekdayStr,
                                                style: AppTheme.bodyStyle(
                                                  fontSize: 12,
                                                  color: AppTheme.primaryBlue,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            const Spacer(),
                                            GestureDetector(
                                              onTap: () {
                                                _dateController.text =
                                                    DateTimeUtils.todayString();
                                              },
                                              child: Text(
                                                'Today',
                                                style: AppTheme.bodyStyle(
                                                  fontSize: 12,
                                                  color: AppTheme.primaryBlue,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 10),
                                            GestureDetector(
                                              onTap: () {
                                                final tomorrow = DateTime.now()
                                                    .add(const Duration(
                                                        days: 1));
                                                _dateController.text =
                                                    DateTimeUtils.formatDdMmYyyy(
                                                        tomorrow);
                                              },
                                              child: Text(
                                                'Tomorrow',
                                                style: AppTheme.bodyStyle(
                                                  fontSize: 12,
                                                  color: AppTheme.primaryBlue,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: _timeController,
                                      keyboardType: TextInputType.number,
                                      inputFormatters: [TimeInputFormatter()],
                                      decoration: InputDecoration(
                                        hintText: '12:00',
                                        suffixIcon: IconButton(
                                          icon: const Icon(
                                            Icons.schedule_rounded,
                                            size: 18,
                                            color: AppTheme.primaryBlue,
                                          ),
                                          tooltip: 'Pick time',
                                          onPressed: _pickTimeFromClock,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  GestureDetector(
                                    onTap: () =>
                                        setState(() => _isAm = !_isAm),
                                    child: AnimatedContainer(
                                      duration:
                                          const Duration(milliseconds: 200),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 17,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppTheme.primaryBlue
                                            .withValues(alpha: 0.08),
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(
                                          color: AppTheme.primaryBlue
                                              .withValues(alpha: 0.3),
                                        ),
                                      ),
                                      child: Text(
                                        _isAm ? 'AM' : 'PM',
                                        style: AppTheme.bodyStyle(
                                          color: AppTheme.primaryBlue,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        _buildFieldMsg(_dateMsg, _isDateErr),
                        const SizedBox(height: 28),

                        if (_currentSenderUsage >= AppConfig.dailySenderLimit)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            decoration: BoxDecoration(
                              color: AppTheme.errorRed.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Center(
                              child: Text(
                                'Daily limit ${AppConfig.dailySenderLimit} reached. Try again tomorrow.',
                                style: AppTheme.bodyStyle(
                                  color: AppTheme.errorRed,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          )
                        else
                          SizedBox(
                            width: double.infinity,
                            height: 54,
                            child: ElevatedButton(
                              onPressed: _submit,
                              child: Text(
                                widget.editEmail != null
                                    ? 'Update Schedule'
                                    : 'Save & Schedule',
                                style: AppTheme.headingStyle(
                                  fontSize: 17,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQuotaBanner() {
    final color = _dateQuotaFull
        ? AppTheme.errorRed
        : (_currentSenderUsage >= 30
            ? AppTheme.warningAmber
            : AppTheme.successGreen);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                _dateQuotaFull
                    ? Icons.block_rounded
                    : (_currentSenderUsage >= 30
                        ? Icons.warning_amber_rounded
                        : Icons.check_circle_outline_rounded),
                size: 15,
                color: color,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _dateQuotaFull
                      ? 'Daily Quota FULL'
                      : 'Sent Today: $_currentSenderUsage / ${AppConfig.dailySenderLimit}',
                  style: AppTheme.bodyStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
          if (_dateQuotaFull) ...[
            const SizedBox(height: 6),
            Text(
              'This sender has already sent ${AppConfig.dailySenderLimit} emails today. Please use a different sender email.',
              style: AppTheme.bodyStyle(
                fontSize: 11,
                color: AppTheme.errorRed,
                fontWeight: FontWeight.w500,
              ),
            ),
          ] else if (_currentSenderUsage > 0) ...[
            const SizedBox(height: 4),
            Text(
              '${AppConfig.dailySenderLimit - _currentSenderUsage} emails remaining for today.',
              style: AppTheme.bodyStyle(fontSize: 11, color: color),
            ),
          ],
        ],
      ),
    ).animate().fade(duration: 250.ms);
  }

  Widget _buildPdfSection() {
    return Column(
      children: [
        GestureDetector(
          onTap: _pickPdf,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: AppTheme.bgSurface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: _pdfPath != null ? AppTheme.primaryBlue : AppTheme.divider,
                width: _pdfPath != null ? 2 : 1,
              ),
            ),
            child: Column(
              children: [
                Icon(
                  _pdfPath != null
                      ? Icons.picture_as_pdf_rounded
                      : Icons.upload_file_rounded,
                  size: 40,
                  color: _pdfPath != null
                      ? AppTheme.primaryBlue
                      : AppTheme.textLight,
                ),
                const SizedBox(height: 10),
                Text(
                  _pdfPath ?? 'Tap to upload PDF',
                  style: AppTheme.bodyStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: _pdfPath != null
                        ? AppTheme.textDark
                        : AppTheme.textLight,
                  ),
                ),
                if (_pdfEmails.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    '${_pdfEmails.length} emails extracted',
                    style: AppTheme.bodyStyle(
                      color: AppTheme.successGreen,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ).animate().fade().scale(),
        ),
        if (_pdfEmails.isNotEmpty) ...[
          const SizedBox(height: 10),
          GestureDetector(
            onTap: () => setState(() => _showPdfEmails = !_showPdfEmails),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: AppTheme.successGreen.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: AppTheme.successGreen.withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.list_alt_rounded,
                    size: 18,
                    color: AppTheme.successGreen,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '${_pdfEmails.length} emails extracted — tap to ${_showPdfEmails ? 'hide' : 'review & edit'}',
                      style: AppTheme.bodyStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.successGreen,
                      ),
                    ),
                  ),
                  Icon(
                    _showPdfEmails
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    color: AppTheme.successGreen,
                  ),
                ],
              ),
            ),
          ),
          if (_showPdfEmails) ...[
            const SizedBox(height: 8),
            Container(
              height: 240,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.divider),
              ),
              child: ListView.separated(
                padding: const EdgeInsets.all(8),
                physics: const BouncingScrollPhysics(),
                itemCount: _isPdfEmailEditing
                    ? _pdfEmailControllers.length
                    : _pdfEmails.length,
                separatorBuilder: (_, __) =>
                    const Divider(height: 1, color: AppTheme.divider),
                itemBuilder: (ctx, idx) {
                  if (_isPdfEmailEditing) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(
                          vertical: 4, horizontal: 4),
                      child: Row(
                        children: [
                          Text(
                            '${idx + 1}.',
                            style: AppTheme.bodyStyle(
                              fontSize: 11,
                              color: AppTheme.textLight,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: TextField(
                              controller: _pdfEmailControllers[idx],
                              style: AppTheme.bodyStyle(fontSize: 13),
                              decoration: const InputDecoration(
                                isDense: true,
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.remove_circle_outline,
                              color: AppTheme.errorRed,
                              size: 18,
                            ),
                            onPressed: () {
                              final removed = _pdfEmailControllers.removeAt(idx);
                              removed.dispose();
                              setState(() => _pdfEmails.removeAt(idx));
                            },
                          ),
                        ],
                      ),
                    );
                  }
                  return Padding(
                    padding:
                        const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                    child: Row(
                      children: [
                        Container(
                          width: 22,
                          height: 22,
                          decoration: BoxDecoration(
                            color: AppTheme.primaryBlue.withValues(alpha: 0.08),
                            shape: BoxShape.circle,
                          ),
                          child: Center(
                            child: Text(
                              '${idx + 1}',
                              style: AppTheme.bodyStyle(
                                fontSize: 10,
                                color: AppTheme.primaryBlue,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _pdfEmails[idx],
                            style: AppTheme.bodyStyle(fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (_isPdfEmailEditing)
                  TextButton.icon(
                    onPressed: () {
                      setState(() {
                        _pdfEmails = _pdfEmailControllers
                            .map((c) => c.text.trim())
                            .where((e) => e.isNotEmpty)
                            .toList();
                        _isPdfEmailEditing = false;
                      });
                    },
                    icon: const Icon(Icons.check_rounded, size: 16),
                    label: const Text('Save Edits'),
                  )
                else
                  TextButton.icon(
                    onPressed: () {
                      for (final c in _pdfEmailControllers) {
                        c.dispose();
                      }
                      _pdfEmailControllers.clear();
                      for (final e in _pdfEmails) {
                        _pdfEmailControllers.add(TextEditingController(text: e));
                      }
                      setState(() => _isPdfEmailEditing = true);
                    },
                    icon: const Icon(Icons.edit_rounded, size: 16),
                    label: const Text('Edit Emails'),
                  ),
              ],
            ),
          ],
        ],
      ],
    );
  }

  Widget _buildDelaySelector() {
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppTheme.primaryBlue.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(14),
          border:
              Border.all(color: AppTheme.primaryBlue.withValues(alpha: 0.15)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.timer_outlined,
                    size: 16, color: AppTheme.primaryBlue),
                const SizedBox(width: 6),
                Text(
                  'Delay Between Emails',
                  style: AppTheme.headingStyle(
                    fontSize: 13,
                    color: AppTheme.primaryBlue,
                  ),
                ),
                const Spacer(),
                Text(
                  _delayMinutes == 0
                      ? 'No delay (fastest)'
                      : '$_delayMinutes min between each email',
                  style: AppTheme.bodyStyle(
                    fontSize: 11,
                    color: _delayMinutes >= 2
                        ? AppTheme.successGreen
                        : AppTheme.warningAmber,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Slower sending reduces the chance of being flagged as spam',
              style: AppTheme.bodyStyle(
                fontSize: 11,
                color: AppTheme.textLight,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [0, 1, 2, 3, 5].map((min) {
                final selected = _delayMinutes == min;
                return Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _delayMinutes = min),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color:
                            selected ? AppTheme.primaryBlue : AppTheme.bgSurface,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: selected
                              ? AppTheme.primaryBlue
                              : AppTheme.divider,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          min == 0 ? 'Off' : '${min}m',
                          style: AppTheme.bodyStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: selected ? Colors.white : AppTheme.textDark,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final IconData icon;
  const _SectionHeader({required this.title, required this.icon});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: AppTheme.primaryBlue),
        const SizedBox(width: 8),
        Text(
          title,
          style: AppTheme.headingStyle(
            fontSize: 15,
            color: AppTheme.primaryBlue,
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
//  RESEND MODAL
// ─────────────────────────────────────────────────────────────────────────────
class ResendModal extends StatefulWidget {
  final ScheduledEmail email;
  const ResendModal({super.key, required this.email});

  @override
  State<ResendModal> createState() => _ResendModalState();
}

class _ResendModalState extends State<ResendModal> {
  final _dateController = TextEditingController();
  final _timeController = TextEditingController();
  bool _isAm = true;
  String? _dateMsg;
  bool _isDateErr = false;

  @override
  void dispose() {
    _dateController.dispose();
    _timeController.dispose();
    super.dispose();
  }

  void _showMsg(String msg, {bool isError = true}) {
    if (!mounted) return;
    setState(() {
      _dateMsg = msg;
      _isDateErr = isError;
    });
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted) setState(() => _dateMsg = null);
    });
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 5),
    );
    if (picked != null && mounted) {
      setState(() => _dateController.text = DateTimeUtils.formatDdMmYyyy(picked));
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.now(),
    );
    if (picked != null && mounted) {
      final parts = DateTimeUtils.format12HourParts(picked.hour, picked.minute);
      setState(() {
        _timeController.text = parts.hhMm;
        _isAm = parts.isAm;
      });
    }
  }

  Future<void> _submit() async {
    final timeStr = '${_timeController.text.trim()} ${_isAm ? "AM" : "PM"}';
    if (!DateTimeUtils.isFutureSchedule(_dateController.text.trim(), timeStr)) {
      _showMsg('Enter a valid future date and time.');
      return;
    }

    final originalName = widget.email.displayTitle;
    final resendName = originalName.contains('(Resend)')
        ? originalName
        : '$originalName (Resend)';
    final newEmail = widget.email.copyWith(
      id: widget.email.id,
      scheduleName: resendName,
      status: 'Scheduled',
      createdAt: DateTimeUtils.todayString(),
      scheduledDate: _dateController.text.trim(),
      scheduledTime: timeStr,
      sentCount: 0,
      recipientStatuses: {},
      lastSentDate: '',
      recipients: widget.email.recipients.toSet().toList(),
      clearQueuedAfter: true,
    );

    await StorageService.updateEmail(newEmail);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Container(
          height: MediaQuery.of(context).size.height * 0.65,
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
          ),
          child: Column(
            children: [
              Center(
                child: Container(
                  margin: const EdgeInsets.only(top: 12, bottom: 8),
                  width: 48,
                  height: 6,
                  decoration: BoxDecoration(
                    color: AppTheme.textLight.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'Resend Email',
                            style: AppTheme.headingStyle(fontSize: 22),
                          ),
                          const Spacer(),
                          GestureDetector(
                            onTap: () => Navigator.pop(context),
                            child: Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: AppTheme.bgSurface,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Icon(
                                Icons.close,
                                size: 18,
                                color: AppTheme.textMid,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      Text(
                        'Schedule Date & Time',
                        style: AppTheme.headingStyle(
                          fontSize: 14,
                          color: AppTheme.primaryBlue,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: ValueListenableBuilder<TextEditingValue>(
                              valueListenable: _dateController,
                              builder: (context, value, child) {
                                final weekdayStr =
                                    DateTimeUtils.getWeekdayString(value.text);
                                return Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    TextField(
                                      controller: _dateController,
                                      keyboardType: TextInputType.number,
                                      inputFormatters: [DateInputFormatter()],
                                      decoration: InputDecoration(
                                        hintText: 'DD/MM/YYYY',
                                        prefixIcon: const Icon(
                                          Icons.calendar_today_rounded,
                                          size: 18,
                                        ),
                                        suffixIcon: IconButton(
                                          icon: const Icon(Icons.event_rounded,
                                              size: 18,
                                              color: AppTheme.primaryBlue),
                                          onPressed: _pickDate,
                                        ),
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.only(
                                          top: 4, left: 4, right: 4),
                                      child: Row(
                                        children: [
                                          if (weekdayStr.isNotEmpty)
                                            Text(
                                              weekdayStr,
                                              style: AppTheme.bodyStyle(
                                                fontSize: 12,
                                                color: AppTheme.primaryBlue,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          const Spacer(),
                                          GestureDetector(
                                            onTap: () {
                                              _dateController.text =
                                                  DateTimeUtils.todayString();
                                            },
                                            child: Text(
                                              'Today',
                                              style: AppTheme.bodyStyle(
                                                fontSize: 12,
                                                color: AppTheme.primaryBlue,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          GestureDetector(
                                            onTap: () {
                                              final tomorrow = DateTime.now()
                                                  .add(const Duration(days: 1));
                                              _dateController.text =
                                                  DateTimeUtils.formatDdMmYyyy(
                                                      tomorrow);
                                            },
                                            child: Text(
                                              'Tomorrow',
                                              style: AppTheme.bodyStyle(
                                                fontSize: 12,
                                                color: AppTheme.primaryBlue,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _timeController,
                              keyboardType: TextInputType.number,
                              inputFormatters: [TimeInputFormatter()],
                              decoration: InputDecoration(
                                hintText: 'HH:MM',
                                prefixIcon: const Icon(
                                    Icons.access_time_rounded,
                                    size: 18),
                                suffixIcon: IconButton(
                                  icon: const Icon(Icons.schedule_rounded,
                                      size: 18, color: AppTheme.primaryBlue),
                                  onPressed: _pickTime,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              onTap: () => setState(() => _isAm = true),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 200),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                decoration: BoxDecoration(
                                  color: _isAm
                                      ? AppTheme.primaryBlue
                                      : AppTheme.bgSurface,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: _isAm
                                        ? AppTheme.primaryBlue
                                        : AppTheme.divider,
                                  ),
                                ),
                                child: Center(
                                  child: Text(
                                    'AM',
                                    style: AppTheme.bodyStyle(
                                      fontWeight: FontWeight.w600,
                                      color: _isAm
                                          ? Colors.white
                                          : AppTheme.textMid,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: GestureDetector(
                              onTap: () => setState(() => _isAm = false),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 200),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                                decoration: BoxDecoration(
                                  color: !_isAm
                                      ? AppTheme.primaryBlue
                                      : AppTheme.bgSurface,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: !_isAm
                                        ? AppTheme.primaryBlue
                                        : AppTheme.divider,
                                  ),
                                ),
                                child: Center(
                                  child: Text(
                                    'PM',
                                    style: AppTheme.bodyStyle(
                                      fontWeight: FontWeight.w600,
                                      color: !_isAm
                                          ? Colors.white
                                          : AppTheme.textMid,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (_dateMsg != null) ...[
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: (_isDateErr
                                    ? AppTheme.errorRed
                                    : AppTheme.successGreen)
                                .withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            _dateMsg!,
                            style: AppTheme.bodyStyle(
                              color: _isDateErr
                                  ? AppTheme.errorRed
                                  : AppTheme.successGreen,
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 28),
                      SizedBox(
                        width: double.infinity,
                        height: 54,
                        child: ElevatedButton(
                          onPressed: _submit,
                          child: const Text('Resend Schedule'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AnimatedDropdownPicker extends StatelessWidget {
  final IconData icon;
  final String hint;
  final List<TemplateItem> items;
  final TemplateItem? selected;
  final ValueChanged<TemplateItem?> onSelected;

  const AnimatedDropdownPicker({
    super.key,
    required this.icon,
    required this.hint,
    required this.items,
    required this.selected,
    required this.onSelected,
  });

  void _showPicker(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) {
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Container(
              margin: const EdgeInsets.all(16),
              padding: const EdgeInsets.symmetric(vertical: 16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: AppTheme.divider,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Text(
                    'Select ${hint.replaceAll('Select ', '')}',
                    style: AppTheme.headingStyle(fontSize: 18),
                  ),
                  const SizedBox(height: 16),
                  if (items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'No saved items yet. Add templates in Settings.',
                        style: AppTheme.bodyStyle(color: AppTheme.textLight),
                      ),
                    )
                  else
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: items.length,
                        separatorBuilder: (_, __) =>
                            const Divider(height: 1, color: AppTheme.divider),
                        itemBuilder: (context, index) {
                          final item = items[index];
                          final isSelected = selected == item;
                          return ListTile(
                            onTap: () {
                              onSelected(item);
                              Navigator.pop(context);
                            },
                            leading: Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? AppTheme.primaryBlue
                                        .withValues(alpha: 0.1)
                                    : AppTheme.bgSurface,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                icon,
                                color: isSelected
                                    ? AppTheme.primaryBlue
                                    : AppTheme.textLight,
                                size: 20,
                              ),
                            ),
                            title: Text(
                              item.name,
                              style: AppTheme.bodyStyle(
                                fontSize: 15,
                                fontWeight: isSelected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: isSelected
                                    ? AppTheme.primaryBlue
                                    : AppTheme.textDark,
                              ),
                            ),
                            trailing: isSelected
                                ? const Icon(Icons.check_circle_rounded,
                                    color: AppTheme.primaryBlue)
                                : null,
                          );
                        },
                      ),
                    ),
                ],
              ),
            ).animate().slideY(begin: 1, end: 0, curve: Curves.easeOutQuart).fade(),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        FocusScope.of(context).unfocus();
        _showPicker(context);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: AppTheme.bgSurface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected != null
                ? AppTheme.primaryBlue.withValues(alpha: 0.5)
                : AppTheme.divider,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 20,
              color:
                  selected != null ? AppTheme.primaryBlue : AppTheme.textLight,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                selected?.name ?? hint,
                style: AppTheme.bodyStyle(
                  fontSize: 14,
                  fontWeight:
                      selected != null ? FontWeight.w600 : FontWeight.w400,
                  color:
                      selected != null ? AppTheme.textDark : AppTheme.textMid,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Icon(Icons.keyboard_arrow_down_rounded,
                size: 20, color: AppTheme.textLight),
          ],
        ),
      ),
    );
  }
}

class ConflictOption extends StatefulWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const ConflictOption({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  State<ConflictOption> createState() => _ConflictOptionState();
}

class _ConflictOptionState extends State<ConflictOption> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      onTapDown: (_) => setState(() => _hovered = true),
      onTapUp: (_) => setState(() => _hovered = false),
      onTapCancel: () => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: widget.color.withValues(alpha: _hovered ? 0.12 : 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: widget.color.withValues(alpha: _hovered ? 0.5 : 0.25),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: widget.color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(widget.icon, color: widget.color, size: 18),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.title,
                    style: AppTheme.headingStyle(
                      fontSize: 14,
                      color: widget.color,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    widget.subtitle,
                    style: AppTheme.bodyStyle(
                      fontSize: 12,
                      color: AppTheme.textMid,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_forward_ios_rounded,
              size: 14,
              color: widget.color.withValues(alpha: 0.6),
            ),
          ],
        ),
      ),
    );
  }
}
