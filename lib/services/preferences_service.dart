import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum PageTurnStyle { curl, slide }

enum ReaderPaperTheme { dark, sepia, light }

/// Persistent user preferences and encrypted SMB credential storage.
class PreferencesService extends ChangeNotifier {
  static final PreferencesService instance = PreferencesService._();
  PreferencesService._();

  static const _kDailyGoal = 'daily_goal_minutes';
  static const _kDarkTheme = 'app_dark_theme';
  static const _kPageTurnStyle = 'page_turn_style';
  static const _kReaderFontSize = 'reader_font_size';
  static const _kReaderPaperTheme = 'reader_paper_theme';
  static const _kAutoSyncSmb = 'auto_sync_smb';
  static const _kLastSyncMs = 'last_sync_ms';
  static const _kWatchedSyncEnabled = 'watched_sync_enabled';
  static const _kReminderEnabled = 'reminder_enabled';
  static const _kWatchedLocalFolders = 'watched_local_folders';
  static const _kDoublePageLandscape = 'double_page_landscape';
  static const _kStackSeries = 'stack_series';

  final FlutterSecureStorage _secure = const FlutterSecureStorage();
  SharedPreferences? _prefs;

  int dailyGoalMinutes = 30;
  bool isDarkTheme = true;
  PageTurnStyle pageTurnStyle = PageTurnStyle.curl;
  double readerFontSize = 18.0;
  ReaderPaperTheme readerPaperTheme = ReaderPaperTheme.dark;
  bool autoSyncSmb = false;
  bool watchedSyncEnabled = false;
  bool reminderEnabled = false;
  DateTime? lastSyncAt;
  List<String> watchedLocalFolders = [];
  bool doublePageLandscape = true;
  bool stackSeries = true;

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    dailyGoalMinutes = _prefs?.getInt(_kDailyGoal) ?? 30;
    isDarkTheme = _prefs?.getBool(_kDarkTheme) ?? true;
    final styleName = _prefs?.getString(_kPageTurnStyle) ?? 'curl';
    pageTurnStyle = PageTurnStyle.values.firstWhere(
      (e) => e.name == styleName,
      orElse: () => PageTurnStyle.curl,
    );
    readerFontSize = _prefs?.getDouble(_kReaderFontSize) ?? 18.0;
    final paperName = _prefs?.getString(_kReaderPaperTheme) ?? 'dark';
    readerPaperTheme = ReaderPaperTheme.values.firstWhere(
      (e) => e.name == paperName,
      orElse: () => ReaderPaperTheme.dark,
    );
    autoSyncSmb = _prefs?.getBool(_kAutoSyncSmb) ?? false;
    watchedSyncEnabled = _prefs?.getBool(_kWatchedSyncEnabled) ?? false;
    reminderEnabled = _prefs?.getBool(_kReminderEnabled) ?? false;
    final lastMs = _prefs?.getInt(_kLastSyncMs);
    lastSyncAt =
        lastMs != null ? DateTime.fromMillisecondsSinceEpoch(lastMs) : null;
    watchedLocalFolders = _prefs?.getStringList(_kWatchedLocalFolders) ?? [];
    doublePageLandscape = _prefs?.getBool(_kDoublePageLandscape) ?? true;
    stackSeries = _prefs?.getBool(_kStackSeries) ?? true;
  }

  Future<void> setWatchedLocalFolders(List<String> folders) async {
    watchedLocalFolders = folders.toSet().toList();
    await _prefs?.setStringList(_kWatchedLocalFolders, watchedLocalFolders);
    notifyListeners();
  }

  Future<void> addWatchedLocalFolder(String folder) async {
    if (watchedLocalFolders.contains(folder)) return;
    await setWatchedLocalFolders([...watchedLocalFolders, folder]);
  }

  Future<void> removeWatchedLocalFolder(String folder) async {
    await setWatchedLocalFolders(
      watchedLocalFolders.where((f) => f != folder).toList(),
    );
  }

  Future<void> setDoublePageLandscape(bool value) async {
    doublePageLandscape = value;
    await _prefs?.setBool(_kDoublePageLandscape, value);
    notifyListeners();
  }

  Future<void> setStackSeries(bool value) async {
    stackSeries = value;
    await _prefs?.setBool(_kStackSeries, value);
    notifyListeners();
  }

  Future<void> setDailyGoalMinutes(int minutes) async {
    dailyGoalMinutes = minutes.clamp(5, 360);
    await _prefs?.setInt(_kDailyGoal, dailyGoalMinutes);
    notifyListeners();
  }

  Future<void> setDarkTheme(bool dark) async {
    isDarkTheme = dark;
    await _prefs?.setBool(_kDarkTheme, dark);
    notifyListeners();
  }

  Future<void> setPageTurnStyle(PageTurnStyle style) async {
    pageTurnStyle = style;
    await _prefs?.setString(_kPageTurnStyle, style.name);
    notifyListeners();
  }

  Future<void> setReaderFontSize(double size) async {
    readerFontSize = size.clamp(13.0, 30.0);
    await _prefs?.setDouble(_kReaderFontSize, readerFontSize);
    notifyListeners();
  }

  Future<void> setReaderPaperTheme(ReaderPaperTheme theme) async {
    readerPaperTheme = theme;
    await _prefs?.setString(_kReaderPaperTheme, theme.name);
    notifyListeners();
  }

  Future<void> setAutoSyncSmb(bool value) async {
    autoSyncSmb = value;
    await _prefs?.setBool(_kAutoSyncSmb, value);
    notifyListeners();
  }

  Future<void> setWatchedSyncEnabled(bool value) async {
    watchedSyncEnabled = value;
    await _prefs?.setBool(_kWatchedSyncEnabled, value);
    notifyListeners();
  }

  Future<void> setReminderEnabled(bool value) async {
    reminderEnabled = value;
    await _prefs?.setBool(_kReminderEnabled, value);
    notifyListeners();
  }

  Future<void> markSyncedNow() async {
    lastSyncAt = DateTime.now();
    await _prefs?.setInt(_kLastSyncMs, lastSyncAt!.millisecondsSinceEpoch);
    notifyListeners();
  }

  Future<void> saveSmbPassword(String serverId, String password) async {
    await _secure.write(key: 'smb_pass_$serverId', value: password);
  }

  Future<String> getSmbPassword(String serverId) async {
    return (await _secure.read(key: 'smb_pass_$serverId')) ?? '';
  }

  Future<void> deleteSmbPassword(String serverId) async {
    await _secure.delete(key: 'smb_pass_$serverId');
  }
}
