import 'dart:convert';

class ScheduledEmail {
  final String id;
  final String senderEmail;
  final String type;
  final List<String> recipients;
  final String subject;
  final String body;
  final String scheduledDate;
  final String scheduledTime;
  final String status;
  final String? scheduleName;
  final int sentCount;
  final int dailyLimit;
  final String? lastSentDate;
  final String? createdAt;

  /// Per-recipient statuses: 'sent', 'failed: ...', 'inProcess', 'pending'
  final Map<String, String> recipientStatuses;

  // ── Merge / Queue fields ──────────────────────────────────────────────
  /// True if this schedule was created by merging two PDF schedules
  final bool isMerged;

  /// IDs of the source PDF schedules that were merged into this one
  final List<String> mergedSourceIds;

  /// sourceId → daily email allocation count (proportional split)
  final Map<String, int> mergeContributions;

  /// sourceId → display name of source schedule
  final Map<String, String> mergeSourceNames;

  /// ID of the PDF schedule this one waits for (Queue After mode)
  final String? queuedAfter;

  /// True if the user manually resumed this schedule during a weekend, bypassing the auto-pause
  final bool forceWeekend;

  /// Delay in minutes between each individual email send (anti-spam)
  /// 0 = no delay (send immediately), 1-5 = wait X minutes between each email
  final int delayMinutes;

  /// Epoch timestamp of last status update (used by watchdog)
  final int lastUpdateEpoch;

  ScheduledEmail({
    required this.id,
    required this.senderEmail,
    required this.type,
    required this.recipients,
    required this.subject,
    required this.body,
    required this.scheduledDate,
    required this.scheduledTime,
    this.status = 'Scheduled',
    this.scheduleName,
    this.sentCount = 0,
    this.dailyLimit = 0,
    this.lastSentDate,
    this.createdAt,
    Map<String, String>? recipientStatuses,
    this.isMerged = false,
    List<String>? mergedSourceIds,
    Map<String, int>? mergeContributions,
    Map<String, String>? mergeSourceNames,
    this.queuedAfter,
    this.forceWeekend = false,
    this.delayMinutes = 0,
    int? lastUpdateEpoch,
  })  : recipientStatuses = recipientStatuses ?? {},
        mergedSourceIds = mergedSourceIds ?? [],
        mergeContributions = mergeContributions ?? {},
        mergeSourceNames = mergeSourceNames ?? {},
        lastUpdateEpoch =
            lastUpdateEpoch ?? DateTime.now().millisecondsSinceEpoch;

  // ── Status convenience helpers ────────────────────────────────────────
  bool get isCompleted => status == 'Success';
  bool get isFailed => status.startsWith('Failed');
  bool get isPaused => status == 'Paused';
  bool get isWeekendPaused => status == 'Paused (Weekend)';
  bool get isLimitReached =>
      status.startsWith('Limit Reached') || status.startsWith('Daily limit');
  bool get isActive =>
      status.startsWith('Doing') ||
      status.startsWith('Sending') ||
      status.startsWith('Day ') ||
      status.startsWith('Merge Day');
  bool get isMultiDayCampaign =>
      (type == 'PDF' || isMerged) && dailyLimit > 0;

  String get displayTitle {
    final name = scheduleName?.trim() ?? '';
    if (name.isNotEmpty) return name;
    final subj = subject.trim();
    if (subj.isNotEmpty) return subj;
    return '(No Subject)';
  }

  ScheduledEmail copyWith({
    String? id,
    String? senderEmail,
    String? type,
    List<String>? recipients,
    String? subject,
    String? body,
    String? scheduledDate,
    String? scheduledTime,
    String? status,
    String? scheduleName,
    int? sentCount,
    int? dailyLimit,
    String? lastSentDate,
    String? createdAt,
    Map<String, String>? recipientStatuses,
    bool? isMerged,
    List<String>? mergedSourceIds,
    Map<String, int>? mergeContributions,
    Map<String, String>? mergeSourceNames,
    String? queuedAfter,
    bool clearQueuedAfter = false,
    bool? forceWeekend,
    int? delayMinutes,
    int? lastUpdateEpoch,
    bool autoUpdateEpoch = true,
  }) {
    return ScheduledEmail(
      id: id ?? this.id,
      senderEmail: senderEmail ?? this.senderEmail,
      type: type ?? this.type,
      recipients: recipients ?? this.recipients,
      subject: subject ?? this.subject,
      body: body ?? this.body,
      scheduledDate: scheduledDate ?? this.scheduledDate,
      scheduledTime: scheduledTime ?? this.scheduledTime,
      status: status ?? this.status,
      scheduleName: scheduleName ?? this.scheduleName,
      sentCount: sentCount ?? this.sentCount,
      dailyLimit: dailyLimit ?? this.dailyLimit,
      lastSentDate: lastSentDate ?? this.lastSentDate,
      createdAt: createdAt ?? this.createdAt,
      recipientStatuses: recipientStatuses ?? this.recipientStatuses,
      isMerged: isMerged ?? this.isMerged,
      mergedSourceIds: mergedSourceIds ?? this.mergedSourceIds,
      mergeContributions: mergeContributions ?? this.mergeContributions,
      mergeSourceNames: mergeSourceNames ?? this.mergeSourceNames,
      queuedAfter: clearQueuedAfter ? null : (queuedAfter ?? this.queuedAfter),
      forceWeekend: forceWeekend ?? this.forceWeekend,
      delayMinutes: delayMinutes ?? this.delayMinutes,
      lastUpdateEpoch: autoUpdateEpoch
          ? DateTime.now().millisecondsSinceEpoch
          : (lastUpdateEpoch ?? this.lastUpdateEpoch),
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'senderEmail': senderEmail,
      'type': type,
      'recipients': recipients,
      'subject': subject,
      'body': body,
      'scheduledDate': scheduledDate,
      'scheduledTime': scheduledTime,
      'status': status,
      'scheduleName': scheduleName,
      'sentCount': sentCount,
      'dailyLimit': dailyLimit,
      'lastSentDate': lastSentDate,
      'createdAt': createdAt,
      'recipientStatuses': recipientStatuses,
      'isMerged': isMerged,
      'mergedSourceIds': mergedSourceIds,
      'mergeContributions': mergeContributions,
      'mergeSourceNames': mergeSourceNames,
      'queuedAfter': queuedAfter,
      'forceWeekend': forceWeekend,
      'delayMinutes': delayMinutes,
      'lastUpdateEpoch': lastUpdateEpoch,
    };
  }

  factory ScheduledEmail.fromMap(Map<String, dynamic> map) {
    final rawRecipients = map['recipients'];
    final recipients = rawRecipients is Iterable
        ? rawRecipients.map((e) => e.toString()).toList()
        : <String>[];

    final rawRecipientStatuses = map['recipientStatuses'];
    final recipientStatuses = rawRecipientStatuses is Map
        ? rawRecipientStatuses
            .map((k, v) => MapEntry(k.toString(), v.toString()))
        : <String, String>{};

    final rawMergedSourceIds = map['mergedSourceIds'];
    final mergedSourceIds = rawMergedSourceIds is Iterable
        ? rawMergedSourceIds.map((e) => e.toString()).toList()
        : <String>[];

    final rawMergeContributions = map['mergeContributions'];
    final mergeContributions = rawMergeContributions is Map
        ? rawMergeContributions.map(
            (k, v) => MapEntry(k.toString(), (v as num?)?.toInt() ?? 0),
          )
        : <String, int>{};

    final rawMergeSourceNames = map['mergeSourceNames'];
    final mergeSourceNames = rawMergeSourceNames is Map
        ? rawMergeSourceNames
            .map((k, v) => MapEntry(k.toString(), v.toString()))
        : <String, String>{};

    return ScheduledEmail(
      id: map['id']?.toString() ?? '',
      senderEmail: map['senderEmail']?.toString() ?? '',
      type: map['type']?.toString() ?? 'Single',
      recipients: recipients,
      subject: map['subject']?.toString() ?? '',
      body: map['body']?.toString() ?? '',
      scheduledDate: map['scheduledDate']?.toString() ?? '',
      scheduledTime: map['scheduledTime']?.toString() ?? '',
      status: map['status']?.toString() ?? 'Scheduled',
      scheduleName: map['scheduleName']?.toString(),
      sentCount: (map['sentCount'] as num?)?.toInt() ?? 0,
      dailyLimit: (map['dailyLimit'] as num?)?.toInt() ?? 0,
      lastSentDate: map['lastSentDate']?.toString(),
      createdAt: map['createdAt']?.toString(),
      recipientStatuses: recipientStatuses,
      isMerged: map['isMerged'] == true,
      mergedSourceIds: mergedSourceIds,
      mergeContributions: mergeContributions,
      mergeSourceNames: mergeSourceNames,
      queuedAfter: map['queuedAfter']?.toString(),
      forceWeekend: map['forceWeekend'] == true,
      delayMinutes: (map['delayMinutes'] as num?)?.toInt() ?? 0,
      lastUpdateEpoch: (map['lastUpdateEpoch'] as num?)?.toInt(),
    );
  }

  String toJson() => json.encode(toMap());

  factory ScheduledEmail.fromJson(String source) =>
      ScheduledEmail.fromMap(json.decode(source) as Map<String, dynamic>);
}
