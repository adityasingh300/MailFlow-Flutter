import 'dart:async';
import 'dart:math';
import 'package:android_alarm_manager_plus/android_alarm_manager_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:google_sign_in/google_sign_in.dart';
import '../config/app_config.dart';
import '../models/scheduled_email.dart';
import '../utils/date_time_utils.dart';
import 'mail_service.dart';
import 'storage_service.dart';

@pragma('vm:entry-point')
void exactAlarmCallback() async {
  WidgetsFlutterBinding.ensureInitialized();
  await BackgroundDispatcher.checkAndSendEmails();
}

class BackgroundDispatcher {
  static Timer? _timer;
  static bool _isChecking = false;

  static final StreamController<void> _updatesController =
      StreamController<void>.broadcast();

  /// Stream emitted whenever the dispatcher modifies schedule state or counts.
  static Stream<void> get onUpdates => _updatesController.stream;

  // Cache of per-sender GoogleSignIn instances
  static final Map<String, GoogleSignIn> _signInCache = {};

  static void _notifyListeners() {
    if (!_updatesController.isClosed) {
      _updatesController.add(null);
    }
  }

  static GoogleSignIn _getSignIn(String senderEmail) {
    return _signInCache.putIfAbsent(
      senderEmail,
      () => GoogleSignIn(
        clientId: AppConfig.googleClientId,
        scopes: AppConfig.gmailScopes,
        forceAccountName: senderEmail,
      ),
    );
  }

  static Future<void> start() async {
    debugPrint('Starting Background Dispatcher...');

    if (AppConfig.isAndroid) {
      try {
        await AndroidAlarmManager.initialize();
        // Periodic fallback every 5 minutes to catch any missed alarms
        await AndroidAlarmManager.periodic(
          const Duration(minutes: 5),
          1,
          exactAlarmCallback,
          wakeup: true,
          rescheduleOnReboot: true,
        );
      } catch (e) {
        debugPrint('AndroidAlarmManager init skipped/failed: $e');
      }
    }

    _timer?.cancel();
    // Poll every 5 seconds while app is open
    _timer = Timer.periodic(const Duration(seconds: 5), (_) async {
      await checkAndSendEmails();
    });

    await checkAndSendEmails();
  }

  static void scheduleExactAlarm(DateTime time, int id) {
    if (!AppConfig.isAndroid) return;
    try {
      AndroidAlarmManager.oneShotAt(
        time,
        id,
        exactAlarmCallback,
        exact: true,
        wakeup: true,
        rescheduleOnReboot: true,
      ).catchError((Object e) {
        debugPrint('Failed to schedule Android exact alarm: $e');
        return false;
      });
    } catch (e) {
      debugPrint('Failed to schedule Android exact alarm: $e');
    }
  }

  static void scheduleExactAlarmForEmail(ScheduledEmail email) {
    if (!AppConfig.isAndroid) return;
    final dt = DateTimeUtils.parseScheduleDateTime(
      email.scheduledDate,
      email.scheduledTime,
    );
    if (dt == null) return;

    final alarmId = email.id.hashCode.abs() % 0x7FFFFFFF;

    // Warm-up alarm 2 minutes BEFORE exact send time
    final warmUpTime = dt.subtract(const Duration(minutes: 2));
    if (warmUpTime.isAfter(DateTime.now())) {
      scheduleExactAlarm(warmUpTime, (alarmId + 9999999) % 0x7FFFFFFF);
    }

    if (dt.isAfter(DateTime.now())) {
      scheduleExactAlarm(dt, alarmId);
    }
  }

  static void stop() {
    _timer?.cancel();
    _timer = null;
    if (AppConfig.isAndroid) {
      try {
        AndroidAlarmManager.cancel(1).catchError((Object e) {
          debugPrint('Failed to cancel Android alarm: $e');
          return false;
        });
      } catch (e) {
        debugPrint('Failed to cancel Android alarm: $e');
      }
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  //  MAIN ENTRY POINT — called every 5 seconds by timer & by alarm callbacks
  // ═════════════════════════════════════════════════════════════════════════
  static Future<void> checkAndSendEmails() async {
    if (_isChecking) return;
    _isChecking = true;
    try {
      await _doCheck();
    } finally {
      _isChecking = false;
    }
  }

  static Future<void> _doCheck() async {
    final emails = await StorageService.getEmails();
    final isSimulation = await StorageService.isSimulationMode();

    // ── Stuck Email Watchdog ───────────────────────────────────────────────
    final nowEpoch = DateTime.now().millisecondsSinceEpoch;
    for (final email in emails) {
      final isStuck = email.status.startsWith('Doing') ||
          email.status.startsWith('Sending') ||
          email.status.endsWith('sending...');
      if (isStuck) {
        final timeSinceLastUpdate = nowEpoch - email.lastUpdateEpoch;
        if (timeSinceLastUpdate > 10 * 60 * 1000) {
          debugPrint(
            'Watchdog: Resetting stuck email ${email.id} (${email.status})',
          );
          await StorageService.updateEmail(email.copyWith(status: 'Scheduled'));
          _notifyListeners();
        }
      }
    }

    final freshEmails = await StorageService.getEmails();

    // ── Process due emails sequentially ────────────────────────────────────
    for (final email in freshEmails) {
      if (email.isCompleted || email.isFailed || email.isPaused) continue;
      if (email.status.startsWith('Doing') ||
          email.status.startsWith('Sending') ||
          email.status.endsWith('sending...')) {
        continue;
      }

      // ── Weekend Auto-Pause Check ─────────────────────────────────────────
      final now = DateTime.now();
      final isWeekend =
          now.weekday == DateTime.saturday || now.weekday == DateTime.sunday;

      if (isWeekend &&
          !email.forceWeekend &&
          !email.isWeekendPaused &&
          !email.isPaused) {
        await StorageService.updateEmail(
          email.copyWith(status: 'Paused (Weekend)'),
        );
        _notifyListeners();
        continue;
      }

      if (!isWeekend && email.isWeekendPaused) {
        final sentCount = email.sentCount;
        final batchSize = email.dailyLimit > 0
            ? email.dailyLimit
            : AppConfig.defaultPdfDailyBatch;
        String newStatus = 'Scheduled';
        if (sentCount > 0) {
          final daysDone = max(1, (sentCount / batchSize).ceil());
          newStatus = 'Day $daysDone: $sentCount/${email.recipients.length} sent';
        }
        await StorageService.updateEmail(
          email.copyWith(status: newStatus, forceWeekend: false),
        );
        _notifyListeners();
        continue;
      }
      if (email.isWeekendPaused) continue;

      // ── Queue-After check ────────────────────────────────────────────────
      if (email.queuedAfter != null && email.queuedAfter!.isNotEmpty) {
        final blockerIdx =
            freshEmails.indexWhere((e) => e.id == email.queuedAfter);
        if (blockerIdx != -1) {
          final blocker = freshEmails[blockerIdx];
          if (!blocker.isCompleted && !blocker.isFailed) {
            continue;
          }
        }
        await StorageService.updateEmail(email.copyWith(clearQueuedAfter: true));
        _notifyListeners();
        continue;
      }

      if (DateTimeUtils.isTimeArrived(
        email.scheduledDate,
        email.scheduledTime,
      )) {
        if (!DateTimeUtils.isTimeOfDayArrived(email.scheduledTime)) continue;

        final today = DateTimeUtils.todayString();
        if (email.lastSentDate == today) continue;

        // ── Resolve token (or simulation token) ────────────────────────────
        String? token;
        if (isSimulation) {
          token = AppConfig.simulatedToken;
        } else {
          token = await _getFreshToken(email.senderEmail);
        }

        if (token == null || token.isEmpty) {
          debugPrint(
            'Dispatcher: No token available for ${email.senderEmail}.',
          );
          await StorageService.updateEmail(
            email.copyWith(
              status:
                  'Failed: Re-authenticate ${email.senderEmail} or enable Simulation Mode',
            ),
          );
          _notifyListeners();
          continue;
        }

        await _processEmailWithToken(
          email,
          token,
          isSimulation: isSimulation || token == AppConfig.simulatedToken,
        );

        if (email.type != 'Single') {
          break;
        }
      }
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  //  TOKEN MANAGEMENT
  // ═════════════════════════════════════════════════════════════════════════
  static Future<String?> _getFreshToken(String senderEmail) async {
    String? token;
    if (AppConfig.supportsGoogleSignIn) {
      try {
        final googleSignIn = _getSignIn(senderEmail);
        var account = googleSignIn.currentUser;
        account ??= await googleSignIn.signInSilently();
        if (account != null && account.email == senderEmail) {
          final auth = await account.authentication;
          token = auth.accessToken;
          if (token != null && token.isNotEmpty) {
            await StorageService.saveAccessToken(senderEmail, token);
          }
        }
      } catch (e) {
        debugPrint('Dispatcher signInSilently failed: $e');
      }
    }

    if (token == null || token.isEmpty) {
      token = await StorageService.getAccessToken(senderEmail);
    }
    return token;
  }

  static Future<String?> _forceRefreshToken(String senderEmail) async {
    if (!AppConfig.supportsGoogleSignIn) return null;
    try {
      final googleSignIn = _getSignIn(senderEmail);
      await googleSignIn.signOut();
      final account = await googleSignIn.signInSilently();
      if (account != null && account.email == senderEmail) {
        final auth = await account.authentication;
        final token = auth.accessToken;
        if (token != null && token.isNotEmpty) {
          await StorageService.saveAccessToken(senderEmail, token);
          return token;
        }
      }
    } catch (e) {
      debugPrint('Dispatcher force-refresh failed: $e');
    }
    return null;
  }

  // ═════════════════════════════════════════════════════════════════════════
  //  DISPATCH HANDLERS
  // ═════════════════════════════════════════════════════════════════════════
  static Future<void> _processEmailWithToken(
    ScheduledEmail email,
    String token, {
    required bool isSimulation,
  }) async {
    try {
      if (email.type == 'Single' && !email.isMerged) {
        await _sendSingle(email, token, isSimulation: isSimulation);
      } else {
        await _sendBatch(email, token, isSimulation: isSimulation);
      }
    } catch (e) {
      debugPrint('Dispatcher error: $e');
    }
  }

  static Future<({String result, String token})> _sendOneWithRetry(
    ScheduledEmail single,
    String token, {
    required bool isSimulation,
  }) async {
    if (isSimulation || token == AppConfig.simulatedToken) {
      await Future.delayed(const Duration(milliseconds: 180));
      return (result: 'Success', token: token);
    }

    var result = await MailService.sendEmailWithReason(
      emailConfig: single,
      accessToken: token,
    );

    if (result.contains('401')) {
      final newToken = await _forceRefreshToken(single.senderEmail);
      if (newToken != null && newToken.isNotEmpty) {
        token = newToken;
        result = await MailService.sendEmailWithReason(
          emailConfig: single,
          accessToken: token,
        );
      }
    }

    return (result: result, token: token);
  }

  static Future<void> _sendSingle(
    ScheduledEmail email,
    String token, {
    required bool isSimulation,
  }) async {
    final recipient = email.recipients.isNotEmpty ? email.recipients.first : '';
    final statuses = Map<String, String>.from(email.recipientStatuses);
    if (recipient.isNotEmpty) statuses[recipient] = 'inProcess';

    final globalUsage =
        await StorageService.getDailySentCount(email.senderEmail);
    if (globalUsage >= AppConfig.dailySenderLimit) {
      if (recipient.isNotEmpty) statuses[recipient] = 'pending';
      await StorageService.updateEmail(
        email.copyWith(
          status:
              'Limit Reached: Daily sender quota (${AppConfig.dailySenderLimit}/${AppConfig.dailySenderLimit}) full. Resumes tomorrow.',
          lastSentDate: DateTimeUtils.todayString(),
          recipientStatuses: statuses,
        ),
      );
      _notifyListeners();
      return;
    }

    await StorageService.updateEmail(
      email.copyWith(status: 'Sending...', recipientStatuses: statuses),
    );
    _notifyListeners();

    final single = email.copyWith(recipients: [recipient]);
    final sendOutcome = await _sendOneWithRetry(
      single,
      token,
      isSimulation: isSimulation,
    );

    if (!await StorageService.emailExists(email.id)) return;

    if (sendOutcome.result == 'Success') {
      if (recipient.isNotEmpty) statuses[recipient] = 'sent';
      await StorageService.incrementDailySentCount(email.senderEmail);
      await StorageService.updateEmail(
        email.copyWith(
          status: 'Success',
          sentCount: 1,
          lastSentDate: DateTimeUtils.todayString(),
          recipientStatuses: statuses,
        ),
      );
    } else {
      if (recipient.isNotEmpty) {
        statuses[recipient] = 'failed: ${sendOutcome.result}';
      }
      await StorageService.updateEmail(
        email.copyWith(
          status: 'Failed: ${sendOutcome.result}',
          recipientStatuses: statuses,
        ),
      );
    }
    _notifyListeners();
  }

  /// Unified sequential batch processor for `Multiple`, `PDF`, and `Merged PDF` campaigns.
  static Future<void> _sendBatch(
    ScheduledEmail email,
    String token, {
    required bool isSimulation,
  }) async {
    final total = email.recipients.length;
    if (total == 0) {
      await StorageService.updateEmail(
        email.copyWith(status: 'Failed: No recipients configured'),
      );
      _notifyListeners();
      return;
    }

    final hasDailyBatch = email.type == 'PDF' || email.isMerged;
    final batchSize = (hasDailyBatch && email.dailyLimit > 0)
        ? email.dailyLimit
        : total;
    final startIdx = email.sentCount.clamp(0, total);
    final endIdx = hasDailyBatch ? min(startIdx + batchSize, total) : total;
    final today = DateTimeUtils.todayString();
    final statuses = Map<String, String>.from(email.recipientStatuses);

    for (final r in email.recipients) {
      statuses.putIfAbsent(r, () => 'pending');
    }

    String mergeLabel = '';
    if (email.isMerged && email.mergeContributions.isNotEmpty) {
      mergeLabel = email.mergeContributions.entries
          .map((e) => '${email.mergeSourceNames[e.key] ?? e.key}: ${e.value}/day')
          .join(' | ');
    }

    bool hitGlobalDailyCap = false;

    for (int i = startIdx; i < endIdx; i++) {
      final latestList = await StorageService.getEmails();
      final idx = latestList.indexWhere((e) => e.id == email.id);
      if (idx == -1) return; // Deleted by user
      final cur = latestList[idx];
      if (cur.isPaused || cur.isWeekendPaused) return;

      final globalUsage =
          await StorageService.getDailySentCount(email.senderEmail);
      if (globalUsage >= AppConfig.dailySenderLimit) {
        hitGlobalDailyCap = true;
        break;
      }

      final recipient = email.recipients[i];
      statuses[recipient] = 'inProcess';

      final inProgressStatus = email.isMerged
          ? 'Merge Day ${((i + 1) / batchSize).ceil()}: ${i + 1}/$total sending...'
          : 'Doing it... (${i + 1}/$total)';

      await StorageService.updateEmail(
        cur.copyWith(
          status: inProgressStatus,
          sentCount: i,
          recipientStatuses: Map.from(statuses),
        ),
      );
      _notifyListeners();

      final single = email.copyWith(recipients: [recipient]);
      String result;
      try {
        final outcome = await _sendOneWithRetry(
          single,
          token,
          isSimulation: isSimulation,
        );
        result = outcome.result;
        token = outcome.token;
      } catch (e) {
        result = 'Error: $e';
      }

      if (!await StorageService.emailExists(email.id)) return;

      if (result == 'Success') {
        statuses[recipient] = 'sent';
        await StorageService.incrementDailySentCount(email.senderEmail);
      } else {
        statuses[recipient] = 'failed: $result';
      }

      final postSendStatus = email.isMerged
          ? 'Merge Day ${((i + 1) / batchSize).ceil()}: ${i + 1}/$total sent'
          : 'Doing it... (${i + 1}/$total)';

      await StorageService.updateEmail(
        cur.copyWith(
          status: postSendStatus,
          sentCount: i + 1,
          recipientStatuses: Map.from(statuses),
        ),
      );
      _notifyListeners();

      if (email.delayMinutes > 0 && i < endIdx - 1) {
        final shouldContinue = await _waitWithInterruptCheck(
          email.id,
          Duration(minutes: email.delayMinutes),
        );
        if (!shouldContinue) return;
      }
    }

    final latestList = await StorageService.getEmails();
    final idx = latestList.indexWhere((e) => e.id == email.id);
    if (idx == -1) return;
    final cur = latestList[idx];
    if (cur.isPaused || cur.isWeekendPaused) return;

    final finalCount = cur.sentCount;
    if (finalCount >= total) {
      await StorageService.updateEmail(
        cur.copyWith(
          status: 'Success',
          sentCount: finalCount,
          lastSentDate: today,
          recipientStatuses: Map.from(statuses),
        ),
      );
    } else if (hitGlobalDailyCap) {
      final daysDone = max(1, (finalCount / batchSize).ceil());
      await StorageService.updateEmail(
        cur.copyWith(
          status:
              'Limit Reached: Day $daysDone ($finalCount/$total sent). Resumes tomorrow.',
          sentCount: finalCount,
          lastSentDate: today,
          recipientStatuses: Map.from(statuses),
        ),
      );
    } else if (email.isMerged) {
      final daysDone = max(1, (finalCount / batchSize).ceil());
      final suffix = mergeLabel.isNotEmpty ? ' [$mergeLabel]' : '';
      await StorageService.updateEmail(
        cur.copyWith(
          status: 'Merge Day $daysDone: $finalCount/$total sent$suffix',
          sentCount: finalCount,
          lastSentDate: today,
          recipientStatuses: Map.from(statuses),
        ),
      );
    } else if (email.type == 'PDF') {
      final daysDone = max(1, (finalCount / batchSize).ceil());
      await StorageService.updateEmail(
        cur.copyWith(
          status: 'Day $daysDone: $finalCount/$total sent. Resumes tomorrow.',
          sentCount: finalCount,
          lastSentDate: today,
          recipientStatuses: Map.from(statuses),
        ),
      );
    }
    _notifyListeners();
  }

  /// Waits for [duration] in short intervals so Pause/Delete reacts promptly.
  static Future<bool> _waitWithInterruptCheck(
    String emailId,
    Duration duration,
  ) async {
    const step = Duration(seconds: 2);
    var remaining = duration;
    while (remaining > Duration.zero) {
      final slice = remaining > step ? step : remaining;
      await Future.delayed(slice);
      remaining -= slice;

      final list = await StorageService.getEmails();
      final idx = list.indexWhere((e) => e.id == emailId);
      if (idx == -1) return false;
      final current = list[idx];
      if (current.isPaused || current.isWeekendPaused) return false;
    }
    return true;
  }

  static void registerSignedInAccount(GoogleSignInAccount account) {
    final googleSignIn = _getSignIn(account.email);
    _signInCache[account.email] = googleSignIn;
  }
}
