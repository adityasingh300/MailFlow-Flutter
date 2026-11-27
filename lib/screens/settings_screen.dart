import 'package:flutter/material.dart';
import '../models/template_item.dart';
import '../services/storage_service.dart';
import '../theme/app_theme.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  List<TemplateItem> _subjects = [];
  List<TemplateItem> _bodies = [];
  List<String> _savedSenders = [];
  bool _simulationMode = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
    _loadAll();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    final templates = await StorageService.getTemplates();
    final senders = await StorageService.getSenderEmails();
    final sim = await StorageService.isSimulationMode();
    if (!mounted) return;
    setState(() {
      _subjects = templates.where((t) => t.type == 'Subject').toList();
      _bodies = templates.where((t) => t.type == 'Body').toList();
      _savedSenders = senders;
      _simulationMode = sim;
    });
  }

  Future<void> _addStarterTemplates() async {
    final existingNames = {..._subjects.map((e) => e.name), ..._bodies.map((e) => e.name)};
    final starters = [
      TemplateItem(
        id: 'starter_subj_1_${DateTime.now().millisecondsSinceEpoch}',
        name: 'Software Engineer Application',
        type: 'Subject',
        content: 'Application for Software Engineer Role — Portfolio & Resume',
      ),
      TemplateItem(
        id: 'starter_subj_2_${DateTime.now().millisecondsSinceEpoch + 1}',
        name: 'Quick Follow-up',
        type: 'Subject',
        content: 'Following up on my recent email',
      ),
      TemplateItem(
        id: 'starter_body_1_${DateTime.now().millisecondsSinceEpoch + 2}',
        name: 'Professional Outreach',
        type: 'Body',
        content:
            '<p>Hi Team,</p><p>I hope you are doing well. I am reaching out to express my interest in potential opportunities with your organization.</p><p>Best regards,<br><b>Aditya Kumar</b></p>',
      ),
    ];

    int added = 0;
    for (final item in starters) {
      if (!existingNames.contains(item.name)) {
        await StorageService.saveTemplate(item);
        added++;
      }
    }
    await _loadAll();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          added > 0
              ? 'Added $added starter template${added == 1 ? '' : 's'}.'
              : 'Starter templates are already present.',
        ),
      ),
    );
  }

  void _showTemplateModal({TemplateItem? editItem, required String type}) {
    final nameController = TextEditingController(text: editItem?.name);
    final contentController = TextEditingController(text: editItem?.content);

    bool containsHtml(String text) =>
        RegExp(r'<[a-zA-Z][^>]*>').hasMatch(text);

    showDialog(
      context: context,
      builder: (dialogContext) {
        String? bodyError;
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Dialog(
              backgroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          editItem == null ? 'New $type' : 'Edit $type',
                          style: AppTheme.headingStyle(fontSize: 20),
                        ),
                        const SizedBox(height: 20),
                        TextField(
                          controller: nameController,
                          decoration: InputDecoration(
                            labelText: 'Template Name',
                            floatingLabelBehavior: FloatingLabelBehavior.always,
                            fillColor:
                                AppTheme.primaryBlue.withValues(alpha: 0.04),
                          ),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: contentController,
                          minLines: type == 'Body' ? 8 : 3,
                          maxLines: type == 'Body' ? 14 : 6,
                          onChanged: (_) {
                            if (type == 'Body' && bodyError != null) {
                              setModalState(() => bodyError = null);
                            }
                          },
                          decoration: InputDecoration(
                            labelText: type == 'Subject'
                                ? 'Subject Line'
                                : 'Email Body (HTML)',
                            hintText: type == 'Subject'
                                ? 'Enter subject template...'
                                : 'Enter HTML body... (e.g. <p>Hello</p><br>Thanks)',
                            floatingLabelBehavior: FloatingLabelBehavior.always,
                            alignLabelWithHint: true,
                            fillColor:
                                AppTheme.primaryBlue.withValues(alpha: 0.04),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide(
                                color: (type == 'Body' && bodyError != null)
                                    ? AppTheme.errorRed
                                    : AppTheme.divider,
                              ),
                            ),
                          ),
                        ),
                        if (type == 'Body') ...[
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              onPressed: () {
                                final raw = contentController.text.trim();
                                if (raw.isEmpty) return;
                                if (!containsHtml(raw)) {
                                  final wrapped = raw
                                      .split('\n\n')
                                      .map(
                                        (p) =>
                                            '<p>${p.replaceAll('\n', '<br>')}</p>',
                                      )
                                      .join('');
                                  contentController.text = wrapped;
                                  setModalState(() => bodyError = null);
                                }
                              },
                              icon: const Icon(Icons.auto_fix_high_rounded,
                                  size: 16),
                              label: const Text('Wrap plain text as HTML'),
                            ),
                          ),
                        ],
                        if (type == 'Body' && bodyError != null) ...[
                          const SizedBox(height: 6),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.errorRed.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: AppTheme.errorRed.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.error_outline_rounded,
                                  color: AppTheme.errorRed,
                                  size: 16,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    bodyError!,
                                    style: AppTheme.bodyStyle(
                                      color: AppTheme.errorRed,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 20),
                        SizedBox(
                          width: double.infinity,
                          height: 50,
                          child: ElevatedButton(
                            onPressed: () async {
                              final name = nameController.text.trim();
                              final content = contentController.text;
                              if (name.isEmpty || content.trim().isEmpty) {
                                setModalState(
                                  () => bodyError =
                                      'Template name and content are required.',
                                );
                                return;
                              }

                              if (type == 'Body' && !containsHtml(content)) {
                                setModalState(
                                  () => bodyError =
                                      'Body must contain HTML tags (e.g. <p>, <b>, <br>) or click "Wrap plain text as HTML".',
                                );
                                return;
                              }

                              final template = TemplateItem(
                                id: editItem?.id ??
                                    DateTime.now()
                                        .millisecondsSinceEpoch
                                        .toString(),
                                name: name,
                                content: content,
                                type: type,
                              );

                              if (editItem != null) {
                                await StorageService.updateTemplate(template);
                              } else {
                                await StorageService.saveTemplate(template);
                              }

                              if (dialogContext.mounted) {
                                Navigator.pop(dialogContext);
                              }
                              _loadAll();
                            },
                            child: Text('Save $type'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    ).then((_) {
      nameController.dispose();
      contentController.dispose();
    });
  }

  Future<void> _deleteTemplate(String id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Confirm Deletion', style: AppTheme.headingStyle(fontSize: 18)),
        content: const Text(
          'Are you sure you want to delete this template? This cannot be undone.',
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel',
                style: TextStyle(color: AppTheme.textMid)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.errorRed),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm != true) return;
    await StorageService.deleteTemplate(id);
    _loadAll();
  }

  Widget _buildTemplateList(List<TemplateItem> items, String type) {
    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                type == 'Subject'
                    ? Icons.subject_rounded
                    : Icons.article_outlined,
                size: 48,
                color: AppTheme.textLight,
              ),
              const SizedBox(height: 12),
              Text(
                'No saved ${type.toLowerCase()} templates yet.',
                style: AppTheme.bodyStyle(color: AppTheme.textMid, fontSize: 15),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: _addStarterTemplates,
                icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                label: const Text('Load Starter Templates'),
              ),
            ],
          ),
        ),
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
          itemCount: items.length,
          itemBuilder: (context, index) {
            final item = items[index];
            return Card(
              elevation: 0,
              color: AppTheme.bgSurface,
              margin: const EdgeInsets.only(bottom: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: AppTheme.divider),
              ),
              child: ListTile(
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                title: Text(
                  item.name,
                  style: AppTheme.headingStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  item.content,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.bodyStyle(
                    color: AppTheme.textMid,
                    fontSize: 13,
                  ),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.edit_rounded,
                          color: AppTheme.primaryBlue),
                      onPressed: () =>
                          _showTemplateModal(editItem: item, type: type),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_rounded,
                          color: AppTheme.errorRed),
                      onPressed: () => _deleteTemplate(item.id),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildGeneralSettingsTab() {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: _simulationMode
                    ? AppTheme.warningAmber.withValues(alpha: 0.08)
                    : AppTheme.bgSurface,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: _simulationMode
                      ? AppTheme.warningAmber.withValues(alpha: 0.4)
                      : AppTheme.divider,
                ),
              ),
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _simulationMode,
                activeThumbColor: AppTheme.warningAmber,
                title: Text(
                  'Simulation / Test Mode',
                  style: AppTheme.headingStyle(fontSize: 16),
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Run the full scheduling, quota, PDF batching, and dispatch pipeline locally without calling the Gmail API. Ideal for desktop/web demos and testing.',
                    style: AppTheme.bodyStyle(
                      fontSize: 13,
                      color: AppTheme.textMid,
                      height: 1.4,
                    ),
                  ),
                ),
                onChanged: (val) async {
                  await StorageService.setSimulationMode(val);
                  setState(() => _simulationMode = val);
                },
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppTheme.divider),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.manage_accounts_outlined,
                          color: AppTheme.primaryBlue, size: 20),
                      const SizedBox(width: 8),
                      Text(
                        'Saved Sender Accounts (${_savedSenders.length})',
                        style: AppTheme.headingStyle(fontSize: 16),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_savedSenders.isEmpty)
                    Text(
                      'No sender accounts saved yet.',
                      style: AppTheme.bodyStyle(color: AppTheme.textLight),
                    )
                  else
                    ..._savedSenders.map(
                      (email) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                          backgroundColor:
                              AppTheme.primaryBlue.withValues(alpha: 0.1),
                          child: Text(
                            email.isNotEmpty ? email[0].toUpperCase() : '?',
                            style: const TextStyle(
                              color: AppTheme.primaryBlue,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        title: Text(email, style: AppTheme.bodyStyle()),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline_rounded,
                              color: AppTheme.errorRed),
                          tooltip: 'Remove sender',
                          onPressed: () async {
                            await StorageService.removeSenderEmail(email);
                            _loadAll();
                          },
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppTheme.divider),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Quick Actions', style: AppTheme.headingStyle(fontSize: 16)),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _addStarterTemplates,
                        icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                        label: const Text('Add Starter Templates'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () async {
                          await StorageService.resetDailyLimits();
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Today\'s daily send counters reset.'),
                            ),
                          );
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.warningAmber,
                          side: const BorderSide(color: AppTheme.warningAmber),
                        ),
                        icon: const Icon(Icons.restart_alt_rounded, size: 18),
                        label: const Text('Reset Today\'s Counters'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final showFab = _tabController.index < 2;
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: const Text('Settings'),
        backgroundColor: Colors.white,
        elevation: 0,
        bottom: TabBar(
          controller: _tabController,
          labelColor: AppTheme.primaryBlue,
          unselectedLabelColor: AppTheme.textMid,
          indicatorColor: AppTheme.primaryBlue,
          tabs: const [
            Tab(text: 'Subjects'),
            Tab(text: 'Bodies'),
            Tab(text: 'Sending & Mode'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildTemplateList(_subjects, 'Subject'),
          _buildTemplateList(_bodies, 'Body'),
          _buildGeneralSettingsTab(),
        ],
      ),
      floatingActionButton: showFab
          ? FloatingActionButton.extended(
              onPressed: () => _showTemplateModal(
                type: _tabController.index == 0 ? 'Subject' : 'Body',
              ),
              label: Text(
                'New Template',
                style: AppTheme.headingStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
              icon: const Icon(Icons.add_rounded, color: Colors.white),
              backgroundColor: AppTheme.primaryBlue,
            )
          : null,
    );
  }
}
