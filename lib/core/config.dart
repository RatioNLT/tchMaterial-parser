/// 本地配置的读写：登录凭据、主题与下载目录。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'auth.dart';

/// 配置项名称与旧版 Python 工具保持一致，方便迁移。
const String _keyAccessToken = 'access_token';
const String _keyMacKey = 'mac_key';
const String _keyTokenDiff = 'token_diff';
const String _keyTheme = 'theme';
const String _keyDownloadDir = 'download_dir';
const String _keyTargetMode = 'target_mode';
const String _keySafTree = 'saf_tree_uri';
const String _keyPermissionAsked = 'permission_asked';
const String _keyFlatSave = 'flat_save';

enum AppThemeMode { system, light, dark, oled }

class AppSettings {
  AppSettings({
    this.credentials = const TokenCredentials(),
    this.theme = AppThemeMode.system,
    this.downloadDir,
    this.targetMode,
    this.safTreeUri,
    this.permissionAsked = false,
    this.flatSave = false,
  });

  TokenCredentials credentials;
  AppThemeMode theme;
  String? downloadDir;

  /// `documents` / `saf` / `downloads`；空表示还没选过。
  String? targetMode;
  String? safTreeUri;

  /// 是否已经在首次启动时询问过存储权限。
  bool permissionAsked;

  /// 扁平保存：不按学段/学科/版别建子目录，文件全部放在根目录下。默认关闭。
  bool flatSave;
}

/// 配置存储；失败时不抛异常，退回默认值（与原工具一致：读不到就用默认配置）。
class SettingsStore {
  static const String _fileName = 'data.json';

  File? _file;

  Future<File> _configFile() async {
    final cached = _file;
    if (cached != null) return cached;
    final directory = await getApplicationSupportDirectory();
    final file = File('${directory.path}${Platform.pathSeparator}$_fileName');
    _file = file;
    return file;
  }

  Future<AppSettings> load() async {
    try {
      final file = await _configFile();
      if (!file.existsSync()) return AppSettings();
      final text = await file.readAsString();
      final data = jsonDecode(text);
      if (data is! Map<String, dynamic>) return AppSettings();

      final token = data[_keyAccessToken];
      final macKey = data[_keyMacKey];
      final diff = data[_keyTokenDiff];
      return AppSettings(
        credentials: TokenCredentials(
          accessToken: token is String ? token : '',
          macKey: macKey is String && macKey.isNotEmpty ? macKey : null,
          diff: diff is String ? int.tryParse(diff) ?? 0 : (diff is int ? diff : 0),
        ),
        theme: switch (data[_keyTheme]) {
          'light' => AppThemeMode.light,
          'dark' => AppThemeMode.dark,
          'oled' => AppThemeMode.oled,
          _ => AppThemeMode.system,
        },
        downloadDir: data[_keyDownloadDir] is String ? data[_keyDownloadDir] as String : null,
        targetMode: data[_keyTargetMode] is String ? data[_keyTargetMode] as String : null,
        safTreeUri: data[_keySafTree] is String ? data[_keySafTree] as String : null,
        permissionAsked: data[_keyPermissionAsked] == true,
        flatSave: data[_keyFlatSave] == true,
      );
    } on Exception {
      return AppSettings();
    }
  }

  Future<void> save(AppSettings settings) async {
    final file = await _configFile();
    await file.parent.create(recursive: true);
    final data = <String, Object?>{
      _keyAccessToken: settings.credentials.accessToken,
      _keyMacKey: settings.credentials.macKey ?? '',
      _keyTokenDiff: settings.credentials.diff.toString(),
      _keyTheme: settings.theme.name,
      if (settings.downloadDir != null) _keyDownloadDir: settings.downloadDir,
      if (settings.targetMode != null) _keyTargetMode: settings.targetMode,
      if (settings.safTreeUri != null) _keySafTree: settings.safTreeUri,
      _keyPermissionAsked: settings.permissionAsked,
      _keyFlatSave: settings.flatSave,
    };
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(data));
  }

  /// 配置位置说明，用于“保存成功”提示。
  Future<String> locationDescription() async {
    try {
      final file = await _configFile();
      return file.path;
    } on Exception {
      return '应用私有目录';
    }
  }
}
