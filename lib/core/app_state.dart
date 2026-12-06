/// 应用级状态：配置、登录凭据、资源树与下载管理器。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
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

  /// 是否需要在首次启动时询问存储位置（Android 未授权“所有文件访问”时）。
  bool needsStoragePrompt = false;

  /// 当前下载目标模式。
  DownloadTarget get target => _downloads.target;

  Future<void> initialize() async {
    _settings = await _store.load();
    if (Platform.isAndroid) {
      final granted = await hasAllFilesAccess();
      final stored = _settings.targetMode;
      if (!granted && stored == null) {
        // 首次启动：先索要权限，由界面弹窗引导
        needsStoragePrompt = true;
        _applyTarget(DownloadTarget.downloads, persist: false);
      } else if (stored == 'saf' && (_settings.safTreeUri?.isNotEmpty ?? false)) {
        _applyTarget(DownloadTarget.saf, persist: false);
      } else if (granted || stored == 'documents') {
        _applyTarget(DownloadTarget.documents, persist: false);
      } else {
        _applyTarget(DownloadTarget.downloads, persist: false);
      }
    } else {
      _applyTarget(DownloadTarget.documents, persist: false);
    }
    _downloadDir = await _currentLocationLabel();
    _downloads.documentsDir = _settings.downloadDir ?? '';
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

  Future<String> _currentLocationLabel() async {
    switch (_downloads.target) {
      case DownloadTarget.documents:
        return documentsDirectory();
      case DownloadTarget.saf:
        final uri = _settings.safTreeUri;
        return uri == null ? '尚未选择目录' : '自选目录（SAF）：${Uri.parse(uri).pathSegments.last}';
      case DownloadTarget.downloads:
        return Platform.isAndroid ? 'Download/$kDownloadSubdirectory' : await documentsDirectory();
    }
  }

  /// 申请“所有文件访问”，成功后切回 Documents。
  Future<bool> requestDocumentsAccess() async {
    final granted = await requestAllFilesAccess() || await hasAllFilesAccess();
    if (granted) {
      _applyTarget(DownloadTarget.documents, persist: true);
      _settings.safTreeUri = null;
      await _store.save(_settings);
      _downloadDir = await _currentLocationLabel();
      needsStoragePrompt = false;
      notifyListeners();
    }
    return granted;
  }

  /// 让用户用 SAF 选择目录。
  Future<bool> chooseSafDirectory() async {
    final uri = await pickDirectory();
    if (uri == null) return false;
    _settings.safTreeUri = uri;
    _applyTarget(DownloadTarget.saf, persist: true);
    await _store.save(_settings);
    _downloadDir = await _currentLocationLabel();
    needsStoragePrompt = false;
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

  /// 使用 Download 目录（不需要敏感权限）。
  Future<void> useDownloadDirectory() async {
    _applyTarget(DownloadTarget.downloads, persist: true);
    await _store.save(_settings);
    _downloadDir = await _currentLocationLabel();
    needsStoragePrompt = false;
    notifyListeners();
  }

  void dismissStoragePrompt() {
    needsStoragePrompt = false;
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
