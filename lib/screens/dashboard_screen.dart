import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:permission_handler/permission_handler.dart';
import '../config/app_config.dart';
import '../models/scheduled_email.dart';
import '../services/dispatcher.dart';
import '../services/storage_service.dart';
import '../theme/app_theme.dart';
import '../widgets/email_dialogs.dart';
import '../widgets/schedule_modal.dart';
import 'email_detail_screen.dart';
import 'email_limit_screen.dart';
import 'settings_screen.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

enum _DashboardFilter { all, scheduled, running, paused, sent, failed }

class _DashboardScreenState extends State<DashboardScreen> {
  List<ScheduledEmail> _history = [];
  bool _isLoading = true;
  bool _isSimulationMode = false;
  int _totalDailySent = 0;
  String _searchQuery = '';
  _DashboardFilter _activeFilter = _DashboardFilter.all;

  Timer? _refreshTimer;
  StreamSubscription<void>? _updatesSub;
  final _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _checkPermissions();
    _loadHistory();
    _refreshTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _loadHistory(),
    );
    _updatesSub = BackgroundDispatcher.onUpdates.listen((_) {
      _loadHistory();
    });
  }

  Future<void> _checkPermissions() async {
    if (!AppConfig.isAndroid) return;
    try {
      if (await Permission.scheduleExactAlarm.isDenied) {
        await Permission.scheduleExactAlarm.request();
      }
    } catch (e) {
      debugPrint('Permission check skipped: $e');
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _updatesSub?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    final history = await StorageService.getEmails();
    final limitsMap = await StorageService.getAllDailyLimits();
    final totalSent = limitsMap.values.fold<int>(0, (sum, val) => sum + val);
    final sim = await StorageService.isSimulationMode();

    if (!mounted) return;
    setState(() {
      _history = history;
      _totalDailySent = totalSent;
      _isSimulationMode = sim;
      _isLoading = false;
    });
  }

  List<ScheduledEmail> get _filteredHistory {
    final q = _searchQuery.trim().toLowerCase();
    return _history.where((item) {
      final matchesFilter = switch (_activeFilter) {
        _DashboardFilter.all => true,
        _DashboardFilter.scheduled =>
          !item.isCompleted &&
              !item.isFailed &&
              !item.isPaused &&
              !item.isWeekendPaused &&
              !item.isActive,
        _DashboardFilter.running => item.isActive,
        _DashboardFilter.paused => item.isPaused || item.isWeekendPaused,
        _DashboardFilter.sent => item.isCompleted,
        _DashboardFilter.failed => item.isFailed,
      };
      if (!matchesFilter) return false;
      if (q.isEmpty) return true;
      return item.displayTitle.toLowerCase().contains(q) ||
          item.subject.toLowerCase().contains(q) ||
          item.senderEmail.toLowerCase().contains(q) ||
          item.recipients.any((r) => r.toLowerCase().contains(q));
    }).toList();
  }

  void _openScheduleModal({ScheduledEmail? existingEmail}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      useSafeArea: true,
      builder: (context) => ScheduleModal(editEmail: existingEmail),
    ).then((_) => _loadHistory());
  }

  void _openResendModal(ScheduledEmail email) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ResendModal(email: email),
    ).then((_) => _loadHistory());
  }

  Future<void> _deleteEmail(String id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Confirm Deletion', style: AppTheme.headingStyle(fontSize: 18)),
        content: const Text(
          'Are you sure you want to delete this schedule? If you delete it, the process will be terminated and this info will be unrecoverable.',
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel',
                style: TextStyle(color: AppTheme.textMid)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.errorRed,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm != true) return;
    await StorageService.deleteEmail(id);
    _loadHistory();
  }

  Future<void> _stopEmail(ScheduledEmail email) async {
    await StorageService.updateEmail(email.copyWith(status: 'Paused'));
    _loadHistory();
  }

  Future<void> _resumeEmail(ScheduledEmail email) async {
    final now = DateTime.now();
    final isWeekend =
        now.weekday == DateTime.saturday || now.weekday == DateTime.sunday;
    bool forceWeekend = false;

    if (isWeekend) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Icon(Icons.warning_amber_rounded, color: AppTheme.errorRed),
              const SizedBox(width: 8),
              Text('Weekend Warning', style: AppTheme.headingStyle(fontSize: 18)),
            ],
          ),
          content: const Text(
            'It is Saturday/Sunday. Recipients may not check emails today. Do you still want to resume?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel',
                  style: TextStyle(color: AppTheme.textMid)),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Resume Anyway'),
            ),
          ],
        ),
      );
      if (confirm != true) return;
      forceWeekend = true;
    }

    final sentCount = email.sentCount;
    final total = email.recipients.length;
    final batchSize = email.dailyLimit > 0
        ? email.dailyLimit
        : AppConfig.defaultPdfDailyBatch;
    String newStatus;
    if (sentCount == 0) {
      newStatus = 'Scheduled';
    } else {
      final daysDone = (sentCount / batchSize).ceil();
      newStatus = 'Day $daysDone: $sentCount/$total sent';
    }
    await StorageService.updateEmail(
      email.copyWith(status: newStatus, forceWeekend: forceWeekend),
    );
    _loadHistory();
  }

  void _showAllContacts() async {
    final contacts = await StorageService.getExtractedEmails();
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (context) => ContactsDialog(contacts: contacts),
    );
  }

  void _showEmailDetails(ScheduledEmail email) {
    showDialog(
      context: context,
      builder: (context) => EmailDetailsDialog(
        email: email,
        primaryColor: AppTheme.primaryBlue,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredHistory;

    return Scaffold(
      backgroundColor: AppTheme.bgWhite,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: RefreshIndicator(
            onRefresh: _loadHistory,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              slivers: [
                SliverAppBar(
                  floating: true,
                  backgroundColor: AppTheme.bgWhite,
                  elevation: 0,
                  surfaceTintColor: Colors.transparent,
                  title: Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppTheme.divider),
                        ),
                        child: Image.asset('assets/Logo.png'),
                      ),
                      const SizedBox(width: 10),
                      Text('MailFlow', style: AppTheme.headingStyle(fontSize: 20)),
                    ],
                  ),
                  actions: [
                    IconButton(
                      icon: const Icon(Icons.contacts_outlined,
                          color: AppTheme.textMid),
                      tooltip: 'Saved Contacts',
                      onPressed: _showAllContacts,
                    ),
                    IconButton(
                      icon: const Icon(Icons.group_outlined,
                          color: AppTheme.textMid),
                      tooltip: 'Email Groups',
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const EmailDetailScreen()),
                      ).then((_) => _loadHistory()),
                    ),
                    IconButton(
                      icon: const Icon(Icons.data_usage_rounded,
                          color: AppTheme.textMid),
                      tooltip: 'Email Limits',
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const EmailLimitScreen()),
                      ).then((_) => _loadHistory()),
                    ),
                    IconButton(
                      icon: const Icon(Icons.settings_outlined,
                          color: AppTheme.textMid),
                      tooltip: 'Settings',
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const SettingsScreen()),
                      ).then((_) => _loadHistory()),
                    ),
                    const SizedBox(width: 8),
                  ],
                  bottom: const PreferredSize(
                    preferredSize: Size.fromHeight(1),
                    child: Divider(height: 1, color: AppTheme.divider),
                  ),
                ),

                if (_isSimulationMode)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: AppTheme.warningAmber.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: AppTheme.warningAmber.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.science_outlined,
                                color: AppTheme.warningAmber, size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Simulation Mode is active — emails are simulated locally without calling Gmail API.',
                                style: AppTheme.bodyStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.textDark,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () async {
                                await StorageService.setSimulationMode(false);
                                _loadHistory();
                              },
                              child: const Text('Disable'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                // Hero CTA card
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: GestureDetector(
                      onTap: () => _openScheduleModal(),
                      child: Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [AppTheme.primaryBlue, AppTheme.accentBlue],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(24),
                          boxShadow: [
                            BoxShadow(
                              color:
                                  AppTheme.primaryBlue.withValues(alpha: 0.28),
                              blurRadius: 20,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 52,
                              height: 52,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: const Icon(Icons.send_rounded,
                                  color: Colors.white, size: 26),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Schedule New Email',
                                    style: AppTheme.headingStyle(
                                      color: Colors.white,
                                      fontSize: 18,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'Tap to set up sender, recipients, subject, body & time',
                                    style: AppTheme.bodyStyle(
                                      color: Colors.white70,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.18),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.arrow_forward_rounded,
                                  color: Colors.white, size: 20),
                            ),
                          ],
                        ),
                      ).animate().fade(duration: 500.ms).slideY(begin: 0.3, end: 0),
                    ),
                  ),
                ),

                // Stats row
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: Row(
                      children: [
                        _StatChip(
                          icon: Icons.schedule_rounded,
                          label: 'Scheduled',
                          value:
                              '${_history.where((e) => !e.isCompleted && !e.isFailed).length}',
                          color: AppTheme.primaryBlue,
                          onTap: () => setState(
                            () => _activeFilter = _DashboardFilter.scheduled,
                          ),
                        ),
                        const SizedBox(width: 12),
                        _StatChip(
                          icon: Icons.check_circle_rounded,
                          label: 'Sent',
                          value:
                              '${_history.where((e) => e.isCompleted).length}',
                          color: AppTheme.successGreen,
                          onTap: () => setState(
                            () => _activeFilter = _DashboardFilter.sent,
                          ),
                        ),
                        const SizedBox(width: 12),
                        _StatChip(
                          icon: Icons.speed_rounded,
                          label: 'Sent Today',
                          value: '$_totalDailySent',
                          color: _totalDailySent >= 150
                              ? AppTheme.errorRed
                              : (_totalDailySent >= 100
                                  ? AppTheme.warningAmber
                                  : AppTheme.textMid),
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => const EmailLimitScreen()),
                          ).then((_) => _loadHistory()),
                        ),
                      ],
                    ).animate(delay: 200.ms).fade(duration: 400.ms),
                  ),
                ),

                // Search & Filters
                if (_history.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
                      child: Column(
                        children: [
                          TextField(
                            controller: _searchController,
                            onChanged: (v) => setState(() => _searchQuery = v),
                            decoration: InputDecoration(
                              hintText:
                                  'Search schedules, subjects, senders, or recipients...',
                              prefixIcon:
                                  const Icon(Icons.search_rounded, size: 18),
                              isDense: true,
                              suffixIcon: _searchQuery.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(Icons.clear_rounded,
                                          size: 18),
                                      onPressed: () {
                                        _searchController.clear();
                                        setState(() => _searchQuery = '');
                                      },
                                    )
                                  : null,
                            ),
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            height: 36,
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              children: _DashboardFilter.values.map((f) {
                                final selected = _activeFilter == f;
                                final label = switch (f) {
                                  _DashboardFilter.all => 'All',
                                  _DashboardFilter.scheduled => 'Scheduled',
                                  _DashboardFilter.running => 'Running',
                                  _DashboardFilter.paused => 'Paused',
                                  _DashboardFilter.sent => 'Sent',
                                  _DashboardFilter.failed => 'Failed',
                                };
                                return Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: ChoiceChip(
                                    label: Text(label),
                                    selected: selected,
                                    onSelected: (_) =>
                                        setState(() => _activeFilter = f),
                                    selectedColor: AppTheme.primaryBlue,
                                    labelStyle: AppTheme.bodyStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: selected
                                          ? Colors.white
                                          : AppTheme.textMid,
                                    ),
                                    backgroundColor: AppTheme.bgSurface,
                                    side: BorderSide(
                                      color: selected
                                          ? AppTheme.primaryBlue
                                          : AppTheme.divider,
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                // Section title
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
                    child: Row(
                      children: [
                        Text(
                          'Scheduled Emails',
                          style: AppTheme.headingStyle(fontSize: 17),
                        ),
                        const Spacer(),
                        Text(
                          '${filtered.length} of ${_history.length}',
                          style: AppTheme.bodyStyle(
                            fontSize: 13,
                            color: AppTheme.textLight,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // Email list
                if (_isLoading)
                  const SliverFillRemaining(
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_history.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: _EmptyState(onTap: () => _openScheduleModal()),
                  )
                else if (filtered.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.filter_list_off_rounded,
                                size: 42, color: AppTheme.textLight),
                            const SizedBox(height: 10),
                            Text(
                              'No schedules match the current filter.',
                              style:
                                  AppTheme.bodyStyle(color: AppTheme.textMid),
                            ),
                            const SizedBox(height: 8),
                            TextButton(
                              onPressed: () {
                                _searchController.clear();
                                setState(() {
                                  _searchQuery = '';
                                  _activeFilter = _DashboardFilter.all;
                                });
                              },
                              child: const Text('Clear Filters'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final item = filtered[index];
                          return _EmailCard(
                            item: item,
                            index: index,
                            onTap: () => _showEmailDetails(item),
                            onEdit: () =>
                                _openScheduleModal(existingEmail: item),
                            onResend: () => _openResendModal(item),
                            onDelete: () => _deleteEmail(item.id),
                            onStop: () => _stopEmail(item),
                            onResume: () => _resumeEmail(item),
                          );
                        },
                        childCount: filtered.length,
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
}

class _StatChip extends StatelessWidget {
  final IconData icon;
  final String label, value;
  final Color color;
  final VoidCallback? onTap;

  const _StatChip({
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: color.withValues(alpha: 0.15)),
          ),
          child: Row(
            children: [
              Icon(icon, color: color, size: 18),
              const SizedBox(width: 6),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      value,
                      style: AppTheme.headingStyle(
                        color: color,
                        fontSize: 17,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      label,
                      style: AppTheme.bodyStyle(
                        color: AppTheme.textLight,
                        fontSize: 10,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final VoidCallback onTap;
  const _EmptyState({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: AppTheme.primaryBlue.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.mail_outline_rounded,
                size: 36,
                color: AppTheme.primaryBlue,
              ),
            ).animate().fade().scale(),
            const SizedBox(height: 20),
            Text(
              'No emails scheduled yet',
              style: AppTheme.headingStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ).animate(delay: 100.ms).fade(),
            const SizedBox(height: 8),
            Text(
              'Tap the card above to schedule\nyour first automated email',
              textAlign: TextAlign.center,
              style: AppTheme.bodyStyle(
                fontSize: 14,
                color: AppTheme.textLight,
              ),
            ).animate(delay: 200.ms).fade(),
            const SizedBox(height: 28),
            ElevatedButton.icon(
              onPressed: onTap,
              icon: const Icon(Icons.add_rounded),
              label: const Text('Schedule Email'),
            ).animate(delay: 300.ms).fade().scale(),
          ],
        ),
      ),
    );
  }
}

class _EmailCard extends StatelessWidget {
  final ScheduledEmail item;
  final int index;
  final VoidCallback onTap, onEdit, onResend, onDelete, onStop, onResume;

  const _EmailCard({
    required this.item,
    required this.index,
    required this.onTap,
    required this.onEdit,
    required this.onResend,
    required this.onDelete,
    required this.onStop,
    required this.onResume,
  });

  Color _statusColor() {
    if (item.isCompleted) return AppTheme.successGreen;
    if (item.isFailed) return AppTheme.errorRed;
    if (item.isPaused || item.isWeekendPaused) return Colors.grey;
    if (item.isActive) return AppTheme.primaryBlue;
    return AppTheme.warningAmber;
  }

  @override
  Widget build(BuildContext context) {
    final clr = _statusColor();
    final total = item.recipients.length;
    final sent = item.sentCount;
    final progress = total > 0 ? (sent / total).clamp(0.0, 1.0) : 0.0;
    final canPause = item.isMultiDayCampaign && item.isActive;
    final canResume =
        item.isMultiDayCampaign && (item.isPaused || item.isWeekendPaused);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppTheme.divider),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: clr.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        item.isMerged
                            ? Icons.merge_rounded
                            : (item.type == 'PDF'
                                ? Icons.picture_as_pdf_rounded
                                : Icons.email_rounded),
                        color: clr,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.displayTitle,
                            style: AppTheme.headingStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 15,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: AppTheme.primaryBlue
                                      .withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  item.isMerged ? 'Merged' : item.type,
                                  style: AppTheme.bodyStyle(
                                    fontSize: 10,
                                    color: AppTheme.primaryBlue,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '$total recipient${total == 1 ? '' : 's'}  •  ${item.scheduledDate}',
                                  style: AppTheme.bodyStyle(
                                    fontSize: 12,
                                    color: AppTheme.textLight,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            item.scheduledTime,
                            style: AppTheme.bodyStyle(
                              fontSize: 12,
                              color: AppTheme.textMid,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          constraints: const BoxConstraints(maxWidth: 145),
                          decoration: BoxDecoration(
                            color: clr.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            item.status,
                            style: AppTheme.bodyStyle(
                              color: clr,
                              fontWeight: FontWeight.w600,
                              fontSize: 10,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (item.isCompleted ||
                                item.isFailed ||
                                item.isLimitReached)
                              Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: _ActionBtn(
                                  icon: Icons.replay_circle_filled_rounded,
                                  color: AppTheme.primaryBlue,
                                  onTap: onResend,
                                ),
                              ),
                            if (!item.isCompleted && !item.isFailed)
                              Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: _ActionBtn(
                                  icon: Icons.edit_rounded,
                                  color: AppTheme.primaryBlue,
                                  onTap: onEdit,
                                ),
                              ),
                            if (canPause)
                              Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: _ActionBtn(
                                  icon: Icons.pause_circle_rounded,
                                  color: AppTheme.warningAmber,
                                  onTap: onStop,
                                ),
                              ),
                            if (canResume)
                              Padding(
                                padding: const EdgeInsets.only(right: 4),
                                child: _ActionBtn(
                                  icon: Icons.play_circle_rounded,
                                  color: AppTheme.successGreen,
                                  onTap: onResume,
                                ),
                              ),
                            _ActionBtn(
                              icon: Icons.delete_rounded,
                              color: AppTheme.errorRed,
                              onTap: onDelete,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
                if (item.isMultiDayCampaign &&
                    !item.isCompleted &&
                    total > 0) ...[
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '$sent / $total sent',
                        style: AppTheme.bodyStyle(
                          fontSize: 11,
                          color: clr,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '${(progress * 100).toStringAsFixed(1)}%',
                        style: AppTheme.bodyStyle(fontSize: 11, color: clr),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: progress,
                      backgroundColor: clr.withValues(alpha: 0.12),
                      valueColor: AlwaysStoppedAnimation<Color>(clr),
                      minHeight: 5,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ).animate().fade(duration: 350.ms, delay: (index * 60).ms).slideX(
            begin: 0.05,
            end: 0,
          ),
    );
  }
}

class _ActionBtn extends StatelessWidget {
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _ActionBtn({
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, color: color, size: 16),
      ),
    );
  }
}
