import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_theme.dart';
import 'auth_service.dart';
import 'daily_report_service.dart';
import 'memory_page.dart';
import 'sync_service.dart';
import 'update_service.dart';

enum AppLanguage { english, arabic }

class AppLanguageStore {
  static const _key = 'milos.language.v1';

  static Future<AppLanguage?> load() async {
    final value = (await SharedPreferences.getInstance()).getString(_key);
    return value == 'ar'
        ? AppLanguage.arabic
        : value == 'en'
        ? AppLanguage.english
        : null;
  }

  static Future<void> save(AppLanguage language) async {
    await (await SharedPreferences.getInstance()).setString(
      _key,
      language == AppLanguage.arabic ? 'ar' : 'en',
    );
  }
}

class LanguageChoicePage extends StatelessWidget {
  const LanguageChoicePage({super.key, required this.onSelected});
  final ValueChanged<AppLanguage> onSelected;

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.of(context).padding.top;
    return Scaffold(
      backgroundColor: kPaper,
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // ── Ink hero ──
                Container(
                  padding: EdgeInsets.fromLTRB(24, topInset + 56, 24, 68),
                  decoration: const BoxDecoration(color: kInk),
                  child: Column(
                    children: [
                      Container(
                        width: 64,
                        height: 64,
                        decoration: const BoxDecoration(
                          color: kOnInkSoft,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.translate_rounded,
                          size: 30,
                          color: kTeal,
                        ),
                      ),
                      const SizedBox(height: 20),
                      const Text(
                        'Choose your language',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.7,
                          color: kWhite,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'اختر لغتك',
                        textDirection: TextDirection.rtl,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: kOnInk,
                        ),
                      ),
                    ],
                  ),
                ),
                // ── Option cards, lifted over the hero edge ──
                Transform.translate(
                  offset: const Offset(0, -40),
                  child: Column(
                    children: [
                      _LanguageCard(
                        title: 'English',
                        caption: 'Continue in English',
                        icon: Icons.language_rounded,
                        onTap: () => onSelected(AppLanguage.english),
                      ),
                      const SizedBox(height: 14),
                      _LanguageCard(
                        title: 'العربية',
                        caption: 'المتابعة بالعربية',
                        icon: Icons.translate_rounded,
                        onTap: () => onSelected(AppLanguage.arabic),
                      ),
                    ],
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

/// One large language option: tinted glyph disc, heavy label, helper line.
class _LanguageCard extends StatelessWidget {
  const _LanguageCard({
    required this.title,
    required this.caption,
    required this.icon,
    required this.onTap,
  });

  final String title;
  final String caption;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: kWhite,
    borderRadius: BorderRadius.circular(AppRadius.lg),
    elevation: 0,
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: const BoxDecoration(
                color: kTealSoft,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 26, color: kTeal),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.4,
                      color: kInk,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    caption,
                    style: const TextStyle(fontSize: 12, color: kMuted),
                  ),
                ],
              ),
            ),
            const Icon(Icons.arrow_forward_rounded, color: kTeal, size: 22),
          ],
        ),
      ),
    ),
  );
}

class LanguageSettingsPage extends StatefulWidget {
  const LanguageSettingsPage({
    super.key,
    required this.selected,
    required this.onSelected,
    this.onDataCleared,
    this.onLoggedOut,
  });
  final AppLanguage selected;
  final ValueChanged<AppLanguage> onSelected;
  final VoidCallback? onDataCleared;
  final VoidCallback? onLoggedOut;

  @override
  State<LanguageSettingsPage> createState() => _LanguageSettingsPageState();
}

class _LanguageSettingsPageState extends State<LanguageSettingsPage> {
  String _t(String en, String ar) =>
      widget.selected == AppLanguage.arabic ? ar : en;

  UpdateInfo? _updateInfo;
  bool _checking = false;
  bool _checkedOnce = false;
  bool _clearing = false;
  String? _email;
  String _serverUrl = AuthStore.defaultServerUrl;
  bool _dailyReportEnabled = false;
  TimeOfDay _dailyReportTime = const TimeOfDay(hour: 20, minute: 0);
  bool _syncing = false;
  List<Map<String, dynamic>> _apiKeys = const [];
  bool _loadingKeys = false;
  bool _creatingKey = false;

  @override
  void initState() {
    super.initState();
    _loadAccountInfo();
  }

  Future<void> _loadAccountInfo() async {
    final session = await AuthStore.loadSession();
    final url = await AuthStore.loadServerUrl();
    final report = await DailyReportService.loadSettings();
    final parts = (report['time'] as String).split(':');
    if (mounted) {
      setState(() {
        _email = session.email;
        _serverUrl = url;
        _dailyReportEnabled = report['enabled'] == true;
        _dailyReportTime = TimeOfDay(
          hour: int.parse(parts[0]),
          minute: int.parse(parts[1]),
        );
      });
    }
    if (session.token != null) {
      _loadApiKeys();
    }
  }

  Future<void> _loadApiKeys() async {
    if (mounted) setState(() => _loadingKeys = true);
    try {
      final keys = await ApiClient.listApiKeys();
      if (mounted) setState(() => _apiKeys = keys);
    } catch (_) {
      if (mounted) setState(() => _apiKeys = const []);
    } finally {
      if (mounted) setState(() => _loadingKeys = false);
    }
  }

  String _keyCreatedLabel(Map<String, dynamic> key) {
    final ms = key['created_at'];
    if (ms is! int) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final mm = d.month.toString().padLeft(2, '0');
    final dd = d.day.toString().padLeft(2, '0');
    return '${d.year}-$mm-$dd';
  }

  Future<void> _createApiKey() async {
    if (_creatingKey) return;
    final ctrl = TextEditingController(text: 'AI connector');
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_t('New API key', 'مفتاح API جديد')),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 64,
          decoration: InputDecoration(
            labelText: _t('Name', 'الاسم'),
            hintText: _t('AI connector', 'موصل الذكاء الاصطناعي'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(_t('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: Text(_t('Create', 'إنشاء')),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || !mounted) return;
    setState(() => _creatingKey = true);
    try {
      final key = await ApiClient.createApiKey(name.trim());
      if (!mounted) return;
      await _showNewApiKey(key);
      await _loadApiKeys();
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_t('Could not create the key.', 'تعذر إنشاء المفتاح.')),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _creatingKey = false);
    }
  }

  Future<void> _showNewApiKey(String key) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_t('Copy your API key', 'انسخ مفتاح API')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _t(
                'Copy it now - it will not be shown again.',
                'انسخه الآن - لن يُعرض مرة أخرى.',
              ),
              style: const TextStyle(fontSize: 13, color: kMuted),
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: kPaper,
                border: Border.all(color: kBorder),
                borderRadius: BorderRadius.circular(8),
              ),
              child: SelectableText(
                key,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: kInk,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(_t('Close', 'إغلاق')),
          ),
          FilledButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: key));
              if (ctx.mounted) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  SnackBar(content: Text(_t('Copied', 'تم النسخ'))),
                );
              }
            },
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: Text(_t('Copy', 'نسخ')),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDeleteKey(Map<String, dynamic> key) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_t('Revoke this API key?', 'حذف هذا المفتاح؟')),
        content: Text(
          _t(
            'Apps using this key lose access immediately. This cannot be undone.',
            'ستفقد التطبيقات المستخدمة لهذا المفتاح الوصول فوراً. لا يمكن التراجع.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(_t('Cancel', 'إلغاء')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: kDanger),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(_t('Revoke', 'حذف المفتاح')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final id = key['id'];
    if (id is! String) return;
    try {
      await ApiClient.deleteApiKey(id);
      await _loadApiKeys();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _t('Could not revoke the key.', 'تعذر حذف المفتاح.'),
            ),
          ),
        );
      }
    }
  }

  bool _serverObscured = true;

  Future<void> _editServerUrl() async {
    final ctrl = TextEditingController(text: _serverUrl);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_t('Server URL', 'رابط الخادم')),
        content: StatefulBuilder(
          builder: (ctx, setSB) {
            return TextField(
              controller: ctrl,
              keyboardType: TextInputType.url,
              autocorrect: false,
              obscureText: _serverObscured,
              decoration: InputDecoration(
                hintText: AuthStore.defaultServerUrl,
                suffixIcon: IconButton(
                  tooltip: _serverObscured
                      ? _t('Show', 'إظهار')
                      : _t('Hide', 'إخفاء'),
                  icon: Icon(
                    _serverObscured
                        ? Icons.visibility_rounded
                        : Icons.visibility_off_rounded,
                  ),
                  onPressed: () =>
                      setSB(() => _serverObscured = !_serverObscured),
                ),
              ),
            );
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(_t('Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: Text(_t('Save', 'حفظ')),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (updated != null && updated.isNotEmpty) {
      await AuthStore.saveServerUrl(updated);
      final saved = await AuthStore.loadServerUrl();
      if (mounted) setState(() => _serverUrl = saved);
    }
  }

  Future<void> _saveDailyReport(bool enabled, TimeOfDay time) async {
    final value =
        '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    await DailyReportService.saveSettings(enabled: enabled, time: value);
    if (mounted) {
      setState(() {
        _dailyReportEnabled = enabled;
        _dailyReportTime = time;
      });
    }
  }

  Future<void> _pickDailyReportTime() async {
    final time = await showTimePicker(
      context: context,
      initialTime: _dailyReportTime,
    );
    if (time != null) await _saveDailyReport(_dailyReportEnabled, time);
  }

  Future<void> _syncNow() async {
    setState(() => _syncing = true);
    final synced = await SyncService.synchronize();
    final reports = synced
        ? await DailyReportService.fetchAndInsertReports()
        : 0;
    final reportError = DailyReportService.lastError;
    if (mounted) {
      setState(() => _syncing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            synced && reportError == null
                ? _t(
                    'Sync complete. $reports new daily reports.',
                    'اكتملت المزامنة. $reports تقارير يومية جديدة.',
                  )
                : _t(
                    'Sync/report fetch failed: ${SyncService.lastError ?? reportError}',
                    'فشلت المزامنة أو جلب التقرير: ${SyncService.lastError ?? reportError}',
                  ),
          ),
        ),
      );
    }
  }

  Future<void> _confirmClearData() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_t('Clear all my data?', 'مسح جميع بياناتي؟')),
        content: Text(
          _t(
            'This will permanently delete all your tasks, archive, progress, habits, and memories from both this phone and the server.',
            'سيؤدي هذا إلى حذف جميع مهامك والأرشيف والتقدم والعادات والذاكرة نهائياً من هذا الهاتف ومن الخادم.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(_t('Cancel', 'إلغاء')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: kDanger,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(_t('Clear my data', 'مسح بياناتي')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _clearing = true);
    try {
      await SyncService.clearAllData();
      widget.onDataCleared?.call();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_t('All data cleared.', 'تم مسح جميع البيانات.')),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: kDanger,
            content: Text(
              _t(
                'Could not clear server data: $e',
                'تعذر مسح بيانات الخادم: $e',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  Future<void> _signOut() async {
    await AuthStore.clearSession();
    if (!mounted) return;
    Navigator.of(context).pop();
    widget.onLoggedOut?.call();
  }

  Future<void> _checkUpdate() async {
    setState(() {
      _checking = true;
      _checkedOnce = true;
    });
    final info = await UpdateService.checkNow();
    if (mounted) {
      setState(() {
        _updateInfo = info;
        _checking = false;
      });
    }
  }

  void _openUrl(String url) {
    // Open URL using platform intent (Android only via am start)
    // On other platforms show a selectable text dialog
    if (Platform.isAndroid) {
      try {
        Process.run('am', [
          'start',
          '--user',
          '0',
          '-a',
          'android.intent.action.VIEW',
          '-d',
          url,
        ]);
        return;
      } catch (_) {}
    }
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_t('Download link', 'رابط التنزيل')),
        content: SelectableText(url),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(_t('Close', 'إغلاق')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const teal = kTeal;
    const ink = kInk;
    const muted = kMuted;

    return Scaffold(
      appBar: AppBar(title: Text(_t('Settings', 'الإعدادات'))),
      body: RadioGroup<AppLanguage>(
        groupValue: widget.selected,
        onChanged: (value) {
          if (value != null) widget.onSelected(value);
        },
        child: ListView(
          children: [
            ListTile(
              title: Text(_t('Language', 'اللغة')),
              subtitle: Text(_t('English', 'العربية')),
            ),
            const RadioListTile(
              value: AppLanguage.english,
              title: Text('English'),
            ),
            const RadioListTile(
              value: AppLanguage.arabic,
              title: Text('العربية'),
            ),
            const Divider(height: 32),
            ListTile(
              leading: const Icon(Icons.psychology_outlined, color: teal),
              title: Text(
                _t("Milos's Memory", 'ذاكرة ميلوس'),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                _t(
                  'View and manage what Milos remembers about you',
                  'عرض وتعديل ما يتذكره المساعد الذكي عنك',
                ),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => MemoryPage(
                      arabic: widget.selected == AppLanguage.arabic,
                    ),
                  ),
                );
              },
            ),
            SwitchListTile(
              title: Text(_t('Scheduled daily report', 'تقرير يومي مجدول')),
              subtitle: Text(
                _t(
                  'Creates a summary of tasks, habits, prayers, streaks, and practical observations.',
                  'ينشئ ملخصاً عن المهام والعادات والصلوات والسلاسل والملاحظات العملية.',
                ),
              ),
              value: _dailyReportEnabled,
              onChanged: (value) => _saveDailyReport(value, _dailyReportTime),
            ),
            ListTile(
              leading: const Icon(Icons.schedule_rounded, color: teal),
              title: Text(_t('Report time', 'وقت التقرير')),
              subtitle: Text(_dailyReportTime.format(context)),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _pickDailyReportTime,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                _t(
                  'The report is generated after this time, with up to 15 minutes of delay. Open Milos and use Sync now to fetch it as a new chat; retry later if delayed.',
                  'يتم إنشاء التقرير بعد هذا الوقت مع احتمال تأخير 15 دقيقة. افتح ميلوس واستخدم «مزامنة الآن» لجلبه كمحادثة جديدة، وأعد المحاولة إذا تأخر.',
                ),
                style: const TextStyle(fontSize: 12, color: muted),
              ),
            ),
            const Divider(height: 32),
            // ─── App Update Section ───────────────────────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _t('App Update', 'تحديث التطبيق'),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                      color: muted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Icon(
                        Icons.info_outline_rounded,
                        size: 16,
                        color: muted,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${_t("Current version", "الإصدار الحالي")}: v${UpdateService.currentVersion}',
                        style: const TextStyle(fontSize: 13, color: ink),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _checking ? null : _checkUpdate,
                      icon: _checking
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.system_update_rounded, size: 18),
                      label: Text(_t('Check for Updates', 'البحث عن تحديث')),
                    ),
                  ),
                  if (_checkedOnce && !_checking) ...[
                    const SizedBox(height: 10),
                    if (_updateInfo == null)
                      Row(
                        children: [
                          const Icon(
                            Icons.check_circle_rounded,
                            size: 16,
                            color: teal,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _t('You\'re up to date ✓', 'أنت على أحدث إصدار ✓'),
                            style: const TextStyle(
                              fontSize: 13,
                              color: teal,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      )
                    else
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: kAmberSoft,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: kOrange
                                .withValues(alpha: 0.4),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${_t("New version available", "إصدار جديد متاح")}: v${_updateInfo!.version}',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: kOrange,
                              ),
                            ),
                            if (_updateInfo!.releaseNotes.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                _updateInfo!.releaseNotes.length > 200
                                    ? '${_updateInfo!.releaseNotes.substring(0, 200)}…'
                                    : _updateInfo!.releaseNotes,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: ink,
                                ),
                              ),
                            ],
                            const SizedBox(height: 10),
                            GestureDetector(
                              onTap: () => _openUrl(_updateInfo!.downloadUrl),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: kOrange,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.download_rounded,
                                      size: 16,
                                      color: Colors.white,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      _t('Download APK', 'تنزيل APK'),
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                  const SizedBox(height: 8),
                ],
              ),
            ),
            const Divider(height: 32),
            // ─── Account & Data Section ───────────────────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _t('Account & Backup', 'الحساب والنسخ الاحتياطي'),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                      color: muted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_email != null)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.person_outline_rounded,
                        color: teal,
                      ),
                      title: Text(
                        _email!,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: ink,
                        ),
                      ),
                      subtitle: Text(_t('Signed in', 'مسجل الدخول')),
                      trailing: TextButton(
                        onPressed: _signOut,
                        child: Text(_t('Sign out', 'خروج')),
                      ),
                    ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.dns_outlined, color: muted),
                    title: Text(_t('Server URL', 'رابط الخادم')),
                    subtitle: Text(
                      _serverUrl,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.edit_outlined, size: 18),
                    onTap: _editServerUrl,
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _syncing ? null : _syncNow,
                      icon: _syncing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.sync_rounded),
                      label: Text(_t('Sync now', 'مزامنة الآن')),
                    ),
                  ),
                  if (SyncService.lastError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        SyncService.lastError!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: kDanger,
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _clearing ? null : _confirmClearData,
                      icon: _clearing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: kDanger,
                              ),
                            )
                          : const Icon(
                              Icons.delete_forever_rounded,
                              color: kDanger,
                            ),
                      label: Text(
                        _t('Clear my data', 'مسح بياناتي'),
                        style: const TextStyle(
                          color: kDanger,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: Color(0xFFFAD2CE)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _t('API keys', 'مفاتيح API'),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.1,
                      color: muted,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _t(
                      'Permanent keys for connecting AI apps (Claude, ChatGPT) to MILOS. Create one, paste it in the connector, revoke it anytime.',
                      'مفاتيح دائمة لتوصيل تطبيقات الذكاء الاصطناعي (كلود، شات جي بي تي) بميلوس. أنشئ مفتاحاً والصقه في الموصل، وألغِه في أي وقت.',
                    ),
                    style: const TextStyle(fontSize: 12, color: muted),
                  ),
                  const SizedBox(height: 8),
                  if (_loadingKeys)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Center(
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    )
                  else if (_apiKeys.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        _t('No API keys yet.', 'لا توجد مفاتيح API بعد.'),
                        style: const TextStyle(fontSize: 13, color: muted),
                      ),
                    )
                  else
                    for (final key in _apiKeys)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.key_rounded, color: teal),
                        title: Text(
                          '${key['name']}',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: ink,
                          ),
                        ),
                        subtitle: Text(
                          '${_t('Created', 'أُنشئ')} ${_keyCreatedLabel(key)}',
                          style: const TextStyle(fontSize: 12, color: muted),
                        ),
                        trailing: IconButton(
                          tooltip: _t('Revoke', 'حذف'),
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            color: kDanger,
                          ),
                          onPressed: () => _confirmDeleteKey(key),
                        ),
                      ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _creatingKey ? null : _createApiKey,
                      icon: _creatingKey
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.add_rounded),
                      label: Text(
                        _t('Create API key', 'إنشاء مفتاح API'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
