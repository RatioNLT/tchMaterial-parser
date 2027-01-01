/// 下载管理：批量解析、限流下载、镜像回退、停止，以及书签与最终落盘。
///
/// 落盘策略：先下载到应用缓存目录，成功后按用户选择的位置发布：
///   * Android：MediaStore 写 Download，或用 SAF 选定的目录；
///   * 桌面端：直接写 Documents 下的目录（或用户自选的目录）。
/// 这样无论目标位置是什么，都不会把半截文件留在公共目录里。
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'download_store.dart';
import 'filenames.dart';
import 'models.dart';
import 'network.dart';
import 'pdf/pdf_outline.dart';
import 'pdf/pdf_types.dart';
import 'platform/platform_service.dart';

/// 私有 CDN 的镜像地址；按原地址优先的顺序尝试。
const List<String> _privateDownloadHosts = <String>[
  'r1-ndr-private.ykt.cbern.com.cn',
  'r2-ndr-private.ykt.cbern.com.cn',
  'r3-ndr-private.ykt.cbern.com.cn',
];

/// 400 多为突发限流：同地址稍等再签一次，比立刻换镜像更好。
const List<Duration> _retryOn400 = <Duration>[Duration(seconds: 1), Duration(seconds: 3)];

/// 批量下载时的最小请求间隔。
const Duration _minRequestInterval = Duration(milliseconds: 200);

/// 同时占用私有 CDN 的任务数上限。
const int _maxConcurrentDownloads = 3;

class DownloadManager extends ChangeNotifier {
  DownloadManager({
    required this.client,
    required this.parser,
    required this.target,
    required this.treeUri,
    this.onChanged,
    DownloadStore? store,
  }) : _store = store ?? DownloadStore();

  final NetworkClient client;
  final ResourceParser parser;
  final VoidCallback? onChanged;

  DownloadTarget target;
  String? treeUri;

  /// 桌面端自选的保存目录；为空时用平台默认目录。
  String documentsDir = '';

  /// 扁平保存：true 时不按学段/学科/版别建子目录。
  bool flatSave = false;

  final List<DownloadTask> _tasks = <DownloadTask>[];
  final DownloadStore _store;
  DateTime _lastPersist = DateTime.fromMillisecondsSinceEpoch(0);
  bool _restoring = false;
  bool _stopping = false;
  bool _parsing = false;
  bool _batchRunning = false;
  DateTime _lastRequest = DateTime.fromMillisecondsSinceEpoch(0);
  String? _statusText;
  double _overall = 0;

  List<DownloadTask> get tasks => List<DownloadTask>.unmodifiable(_tasks);
  bool get busy => _batchRunning || _parsing;
  String? get statusText => _statusText;
  double get overall => _overall;

  void _notify() {
    _recount();
    _schedulePersist();
    onChanged?.call();
    notifyListeners();
  }

  /// 启动时恢复历史任务。只调用一次。
  Future<void> restore() async {
    _restoring = true;
    try {
      final restored = await _store.load();
      if (restored.isEmpty) return;
      // 与本次会话中可能已存在的任务合并：按 url + 保存路径去重
      final existing = <String>{
        for (final task in _tasks) '${task.url}|${task.savePath}',
      };
      for (final task in restored) {
        if (existing.add('${task.url}|${task.savePath}')) _tasks.add(task);
      }
      _notify();
    } finally {
      _restoring = false;
    }
  }

  /// 进度刷新很频繁，持久化按 2 秒节流，避免反复写盘。
  void _schedulePersist() {
    if (_restoring) return;
    final now = DateTime.now();
    if (now.difference(_lastPersist) < const Duration(seconds: 2)) return;
    _lastPersist = now;
    unawaited(_persist());
  }

  Future<void> _persist() async {
    await _store.save(List<DownloadTask>.from(_tasks));
  }

  /// 立即落盘（批结束、删除记录等关键节点调用）。
  Future<void> flushPersistence() async {
    _lastPersist = DateTime.now();
    await _persist();
  }

  @override
  void dispose() {
    unawaited(_persist());
    super.dispose();
  }

  void _recount() {
    if (_tasks.isEmpty) {
      _overall = 0;
      _statusText = null;
      return;
    }
    final finished = _tasks.where((task) => task.finished).length;
    _overall = finished * 100 / _tasks.length;
    final counts = <String, int>{};
    for (final task in _tasks) {
      counts[statusOf(task)] = (counts[statusOf(task)] ?? 0) + 1;
    }
    final parts = <String>['已结束 $finished/${_tasks.length}'];
    for (final key in const <String>['正在停止', '已完成', '已存在', '下载失败', '解析失败', '已停止']) {
      if ((counts[key] ?? 0) > 0) parts.add('$key ${counts[key]}');
    }
    _statusText = parts.join(' · ');
  }

  String statusOf(DownloadTask task) {
    if (task.kind == TaskKind.parse) return '解析失败';
    if (task.finished) {
      if (task.failure != null) return '下载失败';
      if (task.stopped) return '已停止';
      if (task.skipped) return '已存在';
      return '已完成';
    }
    return switch (task.phase) {
      TaskPhase.queued => '排队中',
      TaskPhase.connecting => '正在连接',
      TaskPhase.downloading => '下载中',
      TaskPhase.bookmarking => '写入书签',
      TaskPhase.finished => '已完成',
    };
  }

  String progressText(DownloadTask task) {
    if (task.kind == TaskKind.parse || task.skipped) return '—';
    final progress = task.progress;
    if (progress != null) return '${progress.toStringAsFixed(1)}%';
    return task.downloadedBytes > 0 ? '大小未知' : '—';
  }

  String sizeText(DownloadTask task) {
    if (task.kind == TaskKind.parse || task.skipped) return '—';
    final received = formatBytes(task.downloadedBytes);
    return task.totalBytes > 0 ? '$received / ${formatBytes(task.totalBytes)}' : received;
  }

  String speedText(DownloadTask task) {
    if (task.finished || task.phase != TaskPhase.downloading) return '—';
    final last = task.lastReceived;
    if (last != null && DateTime.now().difference(last) > const Duration(seconds: 3)) {
      return '等待数据';
    }
    return task.bytesPerSecond > 0 ? '${formatBytes(task.bytesPerSecond)}/s' : '计算中';
  }

  /// 解析并下载全部链接。
  Future<void> start({
    required List<String> urls,
    required bool bookmarks,
  }) async {
    if (busy || urls.isEmpty) return;
    _stopping = false;
    _parsing = true;
    _statusText = '正在解析链接';
    _notify();

    final resources = <ResourceInfo>[];
    final seen = <String>{};
    final failedUrls = <String>[];

    for (var i = 0; i < urls.length; i++) {
      _statusText = '正在解析链接 ${i + 1}/${urls.length}';
      _notify();
      try {
        final parsed = await parser.parse(urls[i], bookmarks: bookmarks);
        if (parsed.isEmpty) {
          failedUrls.add(urls[i]);
          continue;
        }
        for (final resource in parsed) {
          if (seen.add(resource.url)) resources.add(resource);
        }
      } on Exception catch (error) {
        failedUrls.add(urls[i]);
        debugPrint('解析失败：${client.redact(error.toString())}');
      }
    }

    _parsing = false;
    for (final url in failedUrls) {
      _tasks.add(DownloadTask(url: url, fileName: '', kind: TaskKind.parse, title: '资源页面解析失败')
        ..finished = true
        ..failure = '未能获取可下载的资源。请检查页面链接、网络连接与 Access Token，再重新解析。');
    }

    if (resources.isEmpty) {
      _statusText = failedUrls.isEmpty ? '没有可下载的资源' : '全部链接解析失败';
      _notify();
      return;
    }

    // 同名文件按出现顺序加序号，避免互相覆盖
    final usedNames = <String>{};
    final batch = <DownloadTask>[];
    for (final resource in resources) {
      var name = downloadFilename(resource);
      final dot = name.lastIndexOf('.');
      final stem = dot > 0 ? name.substring(0, dot) : name;
      final extension = dot > 0 ? name.substring(dot) : '';
      var sequence = 2;
      while (!usedNames.add(filenameKey(name))) {
        name = '$stem ($sequence)$extension';
        sequence++;
      }
      final task = DownloadTask(
        url: resource.url,
        fileName: name,
        subdirectory: flatSave
            ? kFlatFolder
            : <String>[
                kLibraryFolder,
                for (final part in resource.relativeDir) sanitizeFilename(part),
              ].join('/'),
        chapters: resource.chapters,
        title: name,
      );
      _tasks.add(task);
      batch.add(task);
    }
    _notify();
    await _runBatch(batch);
  }

  /// 重试失败或已停止的任务。
  Future<void> retryFailed() async {
    if (busy) return;
    final pending = _tasks
        .where((task) => task.kind == TaskKind.download && task.finished && (task.failure != null || task.stopped))
        .toList();
    for (final task in pending) {
      task
        ..downloadedBytes = 0
        ..totalBytes = 0
        ..finished = false
        ..skipped = false
        ..stopped = false
        ..failure = null
        ..details = null
        ..bytesPerSecond = 0
        ..phase = TaskPhase.queued
        ..attempt += 1;
    }
    if (pending.isNotEmpty) await _runBatch(pending);
  }

  void stopAll() {
    _stopping = true;
    for (final task in _tasks) {
      if (!task.finished) task.stopped = true;
    }
    _statusText = '正在停止下载';
    _notify();
  }

  void removeTask(DownloadTask task) {
    if (task.finished) {
      _tasks.remove(task);
      unawaited(flushPersistence());
      _notify();
    }
  }

  void clearCompleted() {
    _tasks.removeWhere((task) => task.group == TaskGroup.complete);
    unawaited(flushPersistence());
    _notify();
  }

  Future<void> _runBatch(List<DownloadTask> batch) async {
    _batchRunning = true;
    final queue = List<DownloadTask>.from(batch.where((task) => !task.finished));
    _notify();
    final workers = <Future<void>>[
      for (var i = 0; i < min(_maxConcurrentDownloads, queue.length); i++) _worker(queue),
    ];
    await Future.wait(workers);
    _batchRunning = false;
    _stopping = false;
    await flushPersistence();
    _notify();
  }

  Future<void> _worker(List<DownloadTask> queue) async {
    while (queue.isNotEmpty) {
      if (_stopping) return;
      final task = queue.removeAt(0);
      if (task.finished) continue;
      await _downloadTask(task);
    }
  }

  Future<void> _downloadTask(DownloadTask task) async {
    final cacheDirectory = await getTemporaryDirectory();
    final tempPath = '${cacheDirectory.path}${Platform.pathSeparator}dl_${task.hashCode}.part';

    void checkStopped() {
      if (_stopping) throw _DownloadStopped();
    }

    try {
      checkStopped();
      task
        ..phase = TaskPhase.connecting
        ..lastReceived = DateTime.now();
      _notify();

      final (response, attempted) = await _openWithMirrors(task.url);
      checkStopped();

      if (response.statusCode >= 400) {
        task.failure = _failureReason(response.statusCode, await _storageErrorCode(response), attempted);
        _notify();
        return;
      }

      final contentLength = int.tryParse(response.headers.value(HttpHeaders.contentLengthHeader) ?? '') ?? 0;
      final encoded = response.headers.value(HttpHeaders.contentEncodingHeader);
      task
        ..totalBytes = encoded == null ? max(0, contentLength) : 0
        ..phase = TaskPhase.downloading;

      final sink = File(tempPath).openWrite();
      var sampledAt = DateTime.now();
      var sampledBytes = 0;
      try {
        await for (final chunk in response) {
          checkStopped();
          if (chunk.isEmpty) continue;
          sink.add(chunk);
          task.downloadedBytes += chunk.length;
          final now = DateTime.now();
          task.lastReceived = now;
          final elapsed = now.difference(sampledAt);
          if (elapsed.inMilliseconds >= 500) {
            task.bytesPerSecond = (task.downloadedBytes - sampledBytes) / (elapsed.inMilliseconds / 1000);
            sampledAt = now;
            sampledBytes = task.downloadedBytes;
            _notify();
          }
        }
      } finally {
        await sink.flush();
        await sink.close();
      }

      checkStopped();
      if (task.totalBytes > 0 && task.downloadedBytes != task.totalBytes) {
        task.failure = '文件下载不完整，需下载 ${task.totalBytes} 字节，实际下载 ${task.downloadedBytes} 字节';
        return;
      }

      if (task.chapters.isNotEmpty) {
        task.phase = TaskPhase.bookmarking;
        _notify();
        await _writeBookmarks(task, tempPath);
      }

      checkStopped();
      // 落盘：按用户选择的位置发布，成功后删除缓存里的临时文件
      final published = await publishFile(
        sourcePath: tempPath,
        fileName: task.fileName,
        target: target,
        directoryOverride: documentsDir.isEmpty ? null : documentsDir,
        subdirectory: task.subdirectory.isEmpty ? null : task.subdirectory,
        treeUri: treeUri,
      );
      task.savePath = published.location;
      await File(tempPath).delete();
    } on _DownloadStopped {
      task.stopped = true;
    } catch (error) {
      if (_stopping) {
        task.stopped = true;
      } else {
        task.failure = client.redact('无法完成下载：$error');
      }
    } finally {
      if (File(tempPath).existsSync()) {
        try {
          await File(tempPath).delete();
        } on FileSystemException catch (error) {
          task.failure = '${task.failure ?? ''}\n无法清理临时文件：$error'.trim();
        }
      }
      task
        ..bytesPerSecond = 0
        ..finished = true
        ..phase = TaskPhase.finished;
      _notify();
    }
  }

  /// 写入书签；失败只降级记录，不影响已下载的文件。
  Future<void> _writeBookmarks(DownloadTask task, String tempPath) async {
    try {
      final bytes = await File(tempPath).readAsBytes();
      final result = PdfBookmarkWriter.addBookmarks(bytes, task.chapters);
      await File(tempPath).writeAsBytes(result.bytes, flush: true);
    } on PdfPasswordRequiredException catch (error) {
      task.details = '${error.message}。已保留原文件，未写入书签。';
    } on PdfFormatException catch (error) {
      task.details = '写入 PDF 书签失败，已保留原文件：${error.message}';
    } on Exception catch (error) {
      task.details = '写入 PDF 书签失败，已保留原文件：${client.redact(error.toString())}';
    }
  }

  Future<(HttpClientResponse, List<String>)> _openWithMirrors(String url) async {
    final attempted = <String>[];
    HttpClientResponse? lastResponse;

    for (final candidate in _mirrorUrls(url)) {
      attempted.add(candidate);
      var retry = 0;
      while (true) {
        if (_stopping) throw _DownloadStopped();
        await _pace();
        final uri = Uri.parse(candidate);
        HttpClientResponse response;
        try {
          response = await client.open(uri, sign: true);
        } on Exception {
          break;
        }
        if (response.statusCode < 400) return (response, attempted);

        lastResponse?.drain<void>().ignore();
        lastResponse = response;
        if (response.statusCode == 401 || response.statusCode == 403) {
          return (response, attempted);
        }
        if (response.statusCode == 400 && retry < _retryOn400.length) {
          await response.drain<void>();
          await Future<void>.delayed(_retryOn400[retry]);
          retry++;
          continue;
        }
        break;
      }
    }
    if (lastResponse != null) return (lastResponse, attempted);
    throw Exception('没有可用的下载地址');
  }

  List<String> _mirrorUrls(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !_privateDownloadHosts.contains(uri.host)) return <String>[url];
    return <String>[
      url,
      for (final host in _privateDownloadHosts)
        if (host != uri.host) uri.replace(host: host).toString(),
    ];
  }

  Future<void> _pace() async {
    final elapsed = DateTime.now().difference(_lastRequest);
    if (elapsed < _minRequestInterval) {
      await Future<void>.delayed(_minRequestInterval - elapsed);
    }
    _lastRequest = DateTime.now();
  }

  Future<String?> _storageErrorCode(HttpClientResponse response) async {
    final bytes = await response
        .fold<List<int>>(<int>[], (buffer, chunk) => buffer..addAll(chunk))
        .timeout(const Duration(seconds: 5));
    final match = RegExp(r'<Code>([^<]+)</Code>').firstMatch(String.fromCharCodes(bytes));
    return match?.group(1);
  }

  String _failureReason(int status, String? errorCode, List<String> attempted) {
    var reason = '服务器返回 HTTP 状态码 $status';
    if (errorCode != null) reason += '（$errorCode）';
    if (status == 401 || status == 403) {
      reason += '，Access Token 可能已过期或无效，请重新设置';
    } else if (status == 400 && errorCode == 'InvalidArgument') {
      reason += '，私有资源暂时无法访问。请稍后重试；若持续失败，请重新设置 Access Token';
    }
    if (attempted.length > 1) reason += '，已尝试 ${attempted.length} 个下载镜像';
    return reason;
  }
}

class _DownloadStopped implements Exception {}
