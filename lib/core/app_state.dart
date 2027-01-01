/// 应用级状态：配置、登录凭据、资源树与下载管理器。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'auth.dart';
import 'catalog.dart';
import 'api.dart';
import 'config.dart';
import 'download.dart';
import 'network.dart';
import 'platform/platform_service.dart';

class AppState extends ChangeNotifier {
  AppState() {
    _client = NetworkClient(credentials: () => credentials);
    _parser = ResourceParser(_client);
    _catalog = CatalogService(_client);
    _downloads = DownloadManager(
      client: _client,
      parser: _parser,
      target: DownloadTarget.documents,
      treeUri: null,
      onChanged: notifyListeners,
    );
  }

  final SettingsStore _store = SettingsStore();
  late final NetworkClient _client;
  late final ResourceParser _parser;
  late final CatalogService _catalog;
  late final DownloadManager _downloads;

  AppSettings _settings = AppSettings();
  Map<String, ResourceNode> _tree = <String, ResourceNode>{};
  bool _loadingTree = false;
  String? _treeError;
  String _downloadDir = '';

  NetworkClient get client => _client;
  DownloadManager get downloads => _downloads;
  AppSettings get settings => _settings;
  TokenCredentials get credentials => _settings.credentials;
  Map<String, ResourceNode> get tree => _tree;
  bool get loadingTree => _loadingTree;
  String? get treeError => _treeError;
  String get downloadDir => _downloadDir;

  bool get hasToken => credentials.accessToken.isNotEmpty;
  bool get hasMacKey => (credentials.macKey ?? '').isNotEmpty;

  /// OLED 模式使用纯黑背景，需要单独的深色主题变体。
  bool get isOled => _settings.theme == AppThemeMode.oled;

  ThemeMode get themeMode => switch (_settings.theme) {
        AppThemeMode.light => ThemeMode.light,
        AppThemeMode.dark => ThemeMode.dark,
        AppThemeMode.oled => ThemeMode.dark,
        AppThemeMode.system => ThemeMode.system,
      };

  /// 当前下载目标模式。
  DownloadTarget get target => _downloads.target;

  Future<void> initialize() async {
    _settings = await _store.load();
    if (Platform.isAndroid) {
      // Android 不使用“所有文件访问”：默认写 Download，用户改过路径时用 SAF 目录
      if (_settings.targetMode == 'saf' && (_settings.safTreeUri?.isNotEmpty ?? false)) {
        _applyTarget(DownloadTarget.saf, persist: false);
      } else {
        _applyTarget(DownloadTarget.downloads, persist: false);
      }
    } else {
      _applyTarget(DownloadTarget.documents, persist: false);
    }
    _downloadDir = await _currentLocationLabel();
    _downloads.documentsDir = _settings.downloadDir ?? '';
    await _downloads.restore();
    _downloads.flatSave = _settings.flatSave;
    await _importLegacyWindowsToken();
    notifyListeners();
    await refreshCatalog();
  }

  void _applyTarget(DownloadTarget mode, {required bool persist}) {
    _downloads.target = mode;
    _downloads.treeUri = _settings.safTreeUri;
    if (persist) {
      _settings.targetMode = switch (mode) {
        DownloadTarget.documents => 'documents',
        DownloadTarget.saf => 'saf',
        DownloadTarget.downloads => 'downloads',
      };
      _settings.permissionAsked = true;
    }
  }

  /// 当前模式的根目录名：扁平保存用 Textbooks，否则用 电子教材。
  String get _folderName => _settings.flatSave ? kFlatFolder : kLibraryFolder;

  Future<String> _currentLocationLabel() async {
    switch (_downloads.target) {
      case DownloadTarget.documents:
        final base = _settings.downloadDir ?? await documentsDirectory();
        return '$base${Platform.pathSeparator}$_folderName';
      case DownloadTarget.saf:
        final uri = _settings.safTreeUri;
        return uri == null ? '尚未选择目录' : '自选目录（SAF）：${Uri.parse(uri).pathSegments.last}';
      case DownloadTarget.downloads:
        return 'Download/$_folderName';
    }
  }

  /// 让用户用 SAF 选择目录。
  Future<bool> chooseSafDirectory() async {
    final uri = await pickDirectory();
    if (uri == null) return false;
    _settings.safTreeUri = uri;
    _applyTarget(DownloadTarget.saf, persist: true);
    await _store.save(_settings);
    _downloadDir = await _currentLocationLabel();
    notifyListeners();
    return true;
  }

  /// 桌面端：用系统对话框选择任意目录。
  Future<bool> chooseCustomDirectory() async {
    final path = await pickDirectoryDialog();
    if (path == null) return false;
    _settings.downloadDir = path;
    _downloadDir = path;
    _downloads.documentsDir = path;
    _applyTarget(DownloadTarget.documents, persist: true);
    await _store.save(_settings);
    notifyListeners();
    return true;
  }

  /// Windows 上如果装过原 Python 版，尝试沿用它的 Token（写在同一注册表键下）。
  Future<void> _importLegacyWindowsToken() async {
    if (!Platform.isWindows || credentials.accessToken.isNotEmpty) return;
    try {
      final result = await Process.run('reg', <String>[
        'query',
        r'HKCU\Software\tchMaterial-parser',
        '/v',
        'AccessToken',
      ]);
      if (result.exitCode != 0) return;
      final match = RegExp(r'AccessToken\s+REG_SZ\s+(\S+)').firstMatch(result.stdout.toString());
      final token = match?.group(1);
      if (token == null || token.isEmpty) return;
      String? macKey;
      final macResult = await Process.run('reg', <String>[
        'query',
        r'HKCU\Software\tchMaterial-parser',
        '/v',
        'MacKey',
      ]);
      if (macResult.exitCode == 0) {
        macKey = RegExp(r'MacKey\s+REG_SZ\s+(\S+)').firstMatch(macResult.stdout.toString())?.group(1);
      }
      _settings.credentials = TokenCredentials(accessToken: token, macKey: macKey);
      await _store.save(_settings);
      debugPrint('已从原版注册表导入 Token');
    } on Exception {
      // 注册表读取失败不影响使用
    }
  }

  /// 恢复为默认的 Download 目录（Android）或默认文档目录（桌面）。
  Future<void> useDefaultDirectory() async {
    _settings.safTreeUri = null;
    _settings.downloadDir = null;
    _applyTarget(Platform.isAndroid ? DownloadTarget.downloads : DownloadTarget.documents, persist: true);
    await _store.save(_settings);
    _downloadDir = await _currentLocationLabel();
    _downloads.documentsDir = '';
    notifyListeners();
  }

  /// 扁平保存开关。
  Future<void> setFlatSave(bool value) async {
    _settings.flatSave = value;
    _downloads.flatSave = value;
    await _store.save(_settings);
    _downloadDir = await _currentLocationLabel();
    notifyListeners();
  }

  Future<AppSettings> refreshSettings() async {
    _settings = await _store.load();
    notifyListeners();
    return _settings;
  }

  Future<void> refreshCatalog() async {
    _loadingTree = true;
    _treeError = null;
    notifyListeners();
    try {
      _tree = await _catalog.fetchResourceList();
      if (_tree.isEmpty) _treeError = '获取资源列表失败，请检查网络后重试';
    } on Exception catch (error) {
      _tree = <String, ResourceNode>{};
      _treeError = '获取资源列表失败：${_client.redact(error.toString())}';
    } finally {
      _loadingTree = false;
      notifyListeners();
    }
  }

  /// 解析链接并返回去重后的资源直链，用于“解析并复制”。
  Future<List<String>> collectDirectLinks(List<String> urls) async {
    final links = <String>[];
    final seen = <String>{};
    for (final url in urls) {
      try {
        final parsed = await _parser.parse(url);
        for (final resource in parsed) {
          if (seen.add(resource.url)) links.add(resource.url);
        }
      } on Exception {
        continue;
      }
    }
    return links;
  }

  /// 保存登录凭据；返回给用户的提示文案。空内容表示清除。
  Future<String> saveToken(String raw) async {
    final parsed = parseTokenInput(raw);
    _settings.credentials = parsed;
    await _store.save(_settings);
    notifyListeners();
    final location = await _store.locationDescription();
    if (parsed.isEmpty) return '登录凭据已清除。\n$location';
    return '登录凭据已保存！\n$location';
  }

  Future<void> setTheme(AppThemeMode mode) async {
    _settings.theme = mode;
    await _store.save(_settings);
    notifyListeners();
  }

  @override
  void dispose() {
    _client.close();
    _downloads.dispose();
    super.dispose();
  }
}
