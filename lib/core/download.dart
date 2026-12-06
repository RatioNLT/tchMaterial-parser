/// 下载管理：批量解析、限流下载、镜像回退、停止与书签写入。
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'filenames.dart';
import 'models.dart';
import 'network.dart';
import 'pdf/pdf_outline.dart';
import 'pdf/pdf_types.dart';

/// 私有 CDN 的镜像地址；按原地址优先的顺序尝试。
const List<String> _privateDownloadHosts = <String>[
  'r1-ndr-private.ykt.cbern.com.cn',
  'r2-ndr-private.ykt.cbern.com.cn',
  'r3-ndr-private.ykt.cbern.com.cn',
];

/// 400 多为突发限流：同地址稍等再签一次，比立刻换镜像更好。
const List<Duration> _retryOn400 = <Duration>[Duration(seconds: 1), Duration(seconds: 3)];

/// 批量下载时的最小请求间隔，避免瞬间打出一串私有 CDN 请求。
const Duration _minRequestInterval = Duration(milliseconds: 200);

/// 同时占用私有 CDN 的任务数上限。
const int _maxConcurrentDownloads = 3;

class DownloadManager extends ChangeNotifier {
  DownloadManager({required this.client, required this.parser, this.onChanged});

  final NetworkClient client;
  final ResourceParser parser;
  final VoidCallback? onChanged;

  final List<DownloadTask> _tasks = <DownloadTask>[];
  final Set<Completer<void>> _cancels = <Completer<void>>{};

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
    onChanged?.call();
    notifyListeners();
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
      final label = statusOf(task);
      counts[label] = (counts[label] ?? 0) + 1;
    }
    final parts = <String>['已结束 $finished/${_tasks.length}'];
    for (final key in const <String>['正在停止', '已完成', '已存在', '下载失败', '解析失败', '已停止']) {
      if ((counts[key] ?? 0) > 0) parts.add('$key ${counts[key]}');
    }
    _statusText = parts.join(' · ');
  }

  /// 任务状态文案，与下载管理列表一致。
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
    if (task.kind == TaskKind.parse) return '—';
    if (task.skipped) return '—';
    final progress = task.progress;
    if (progress != null) return '${progress.toStringAsFixed(1)}%';
    if (task.downloadedBytes > 0) return '大小未知';
    return '—';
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

  /// 解析并下载：先解析所有链接，再为资源分配唯一目标路径后批量下载。
  Future<void> start({
    required List<String> urls,
    required String directory,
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
      _tasks.add(DownloadTask(
        url: url,
        savePath: '',
        kind: TaskKind.parse,
        title: '资源页面解析失败',
      )
        ..finished = true
        ..failure = '未能获取可下载的资源。请检查页面链接、网络连接与 Access Token，再重新解析。');
    }

    if (resources.isEmpty) {
      _statusText = failedUrls.isEmpty ? '没有可下载的资源' : '全部链接解析失败';
      _notify();
      return;
    }

    final paths = allocateDownloadPaths(resources, directory);
    final batch = <DownloadTask>[];
    for (var i = 0; i < resources.length; i++) {
      final task = DownloadTask(
        url: resources[i].url,
        savePath: paths[i],
        chapters: resources[i].chapters,
        title: paths[i].split(Platform.pathSeparator).last,
      );
      if (File(paths[i]).existsSync()) {
        // 目标已存在：视为上一轮已完整下载
        task.skipped = true;
        task.finished = true;
        task.downloadedBytes = File(paths[i]).lengthSync();
      }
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
      if (File(task.savePath).existsSync()) {
        task
          ..failure = '目标位置已有文件。请重新选择保存位置，以免覆盖已有内容。'
          ..finished = true;
        continue;
      }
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
    final retryable = pending.where((task) => !task.finished).toList();
    if (retryable.isNotEmpty) await _runBatch(retryable);
  }

  /// 停止当前批次：进行中的任务尽快收尾，排队中的任务不再发起请求。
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
      _notify();
    }
  }

  void clearCompleted() {
    _tasks.removeWhere((task) => task.group == TaskGroup.complete);
    _notify();
  }

  Future<void> _runBatch(List<DownloadTask> batch) async {
    _batchRunning = true;
    final queue = List<DownloadTask>.from(batch.where((task) => !task.finished));
    _notify();

    final workers = <Future<void>>[];
    for (var i = 0; i < min(_maxConcurrentDownloads, queue.length); i++) {
      workers.add(_worker(queue));
    }
    await Future.wait(workers);

    _batchRunning = false;
    _stopping = false;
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
    final tempPath = '${task.savePath}.tmp';
    final cancel = Completer<void>();
    _cancels.add(cancel);
    var tempCreated = false;

    void checkStopped() {
      if (_stopping) throw _DownloadStopped();
    }

    try {
      checkStopped();
      task
        ..phase = TaskPhase.connecting
        ..lastReceived = DateTime.now();
      _notify();

      final (response, attempted) = await _openWithMirrors(task.url, cancel.future);
      checkStopped();

      if (response.statusCode >= 400) {
        final errorCode = await _storageErrorCode(response);
        task.failure = _failureReason(response.statusCode, errorCode, attempted);
        _notify();
        return;
      }

      final contentLength = int.tryParse(response.headers.value(HttpHeaders.contentLengthHeader) ?? '') ?? 0;
      final encoded = response.headers.value(HttpHeaders.contentEncodingHeader);
      task
        ..totalBytes = encoded == null ? max(0, contentLength) : 0
        ..phase = TaskPhase.downloading;

      await Directory(File(task.savePath).parent.path).create(recursive: true);
      final sink = File(tempPath).openWrite();
      tempCreated = true;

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
        try {
          final bytes = await File(tempPath).readAsBytes();
          final result = PdfBookmarkWriter.addBookmarks(bytes, task.chapters);
          await File(tempPath).writeAsBytes(result.bytes, flush: true);
        } on PdfPasswordRequiredException catch (error) {
          // 有打开密码：保留原文件，不写入书签，但下载依然算成功
          task.details = '${error.message}。已保留原文件，未写入书签。';
        } on Exception catch (error) {
          task.details = '写入 PDF 书签失败，已保留原文件：${client.redact(error.toString())}';
        }
      }

      checkStopped();
      await File(tempPath).rename(task.savePath);
      tempCreated = false;
    } on _DownloadStopped {
      task.stopped = true;
    } on Exception catch (error) {
      if (_stopping) {
        task.stopped = true;
      } else {
        task.failure = client.redact('无法完成下载：$error');
      }
    } finally {
      _cancels.remove(cancel);
      if (tempCreated) {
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

  /// 私有 CDN 镜像与 400 退避重试。
  Future<(HttpClientResponse, List<String>)> _openWithMirrors(String url, Future<void> cancel) async {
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
        // 401/403 换镜像也没用；400 多半是限流，同地址退避一次。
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
    // 对象存储的错误响应是 XML，取其中的 <Code> 值
    final bytes = await response
        .fold<List<int>>(<int>[], (buffer, chunk) => buffer..addAll(chunk))
        .timeout(const Duration(seconds: 5));
    final text = String.fromCharCodes(bytes);
    final match = RegExp(r'<Code>([^<]+)</Code>').firstMatch(text);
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
