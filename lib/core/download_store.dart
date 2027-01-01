/// 下载任务的持久化：退出后保留记录，重启后仍可查看与重试。
///
/// 只保存“结果”与定位信息（含章节，重试时还能写书签），不保存瞬时速度等运行态数据。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'models.dart';

class DownloadStore {
  static const String _fileName = 'download_tasks.json';
  static const int _formatVersion = 1;

  /// 最多保留多少条历史记录，避免文件无限增长。
  static const int maxTasks = 300;

  File? _file;

  Future<File> _configFile() async {
    final cached = _file;
    if (cached != null) return cached;
    final directory = await getApplicationSupportDirectory();
    final file = File('${directory.path}${Platform.pathSeparator}$_fileName');
    _file = file;
    return file;
  }

  /// 读取历史任务并做一致性修复：
  ///   * 退出时没下完的 → 标记为“已停止”，而不是一直显示进行中；
  ///   * 记录里的文件已被删除 → 在详情里注明，避免“已完成但找不到文件”。
  Future<List<DownloadTask>> load() async {
    try {
      final file = await _configFile();
      if (!file.existsSync()) return <DownloadTask>[];
      final data = jsonDecode(await file.readAsString());
      if (data is! Map<String, dynamic>) return <DownloadTask>[];
      final rawTasks = data['tasks'];
      if (rawTasks is! List) return <DownloadTask>[];

      final tasks = <DownloadTask>[];
      for (final raw in rawTasks) {
        if (raw is! Map) continue;
        final task = _fromJson(Map<String, dynamic>.from(raw));
        if (task == null) continue;
        _repair(task);
        tasks.add(task);
      }
      return tasks;
    } on Exception {
      // 记录损坏时不影响使用，直接从空列表开始
      return <DownloadTask>[];
    }
  }

  Future<void> save(List<DownloadTask> tasks) async {
    try {
      final file = await _configFile();
      await file.parent.create(recursive: true);
      // 只保留最近的若干条；未完成的也要保留（正常不会出现）
      final trimmed = tasks.length > maxTasks ? tasks.sublist(tasks.length - maxTasks) : tasks;
      final data = <String, Object?>{
        'version': _formatVersion,
        'tasks': <Object?>[for (final task in trimmed) _toJson(task)],
      };
      await file.writeAsString(jsonEncode(data));
    } on Exception {
      // 写失败不应打断下载
    }
  }

  // ------------------------------------------------------------------ 序列化

  static Map<String, Object?> _toJson(DownloadTask task) {
    return <String, Object?>{
      'url': task.url,
      'fileName': task.fileName,
      'subdirectory': task.subdirectory,
      'kind': task.kind.name,
      'title': task.title,
      'savePath': task.savePath,
      'downloadedBytes': task.downloadedBytes,
      'totalBytes': task.totalBytes,
      'finished': task.finished,
      'stopped': task.stopped,
      'skipped': task.skipped,
      'failure': task.failure,
      'details': task.details,
      'attempt': task.attempt,
      'chapters': <Object?>[for (final chapter in task.chapters) _chapterToJson(chapter)],
    };
  }

  static DownloadTask? _fromJson(Map<String, dynamic> data) {
    final url = data['url'];
    final fileName = data['fileName'];
    if (url is! String || fileName is! String) return null;
    final task = DownloadTask(
      url: url,
      fileName: fileName,
      subdirectory: data['subdirectory'] is String ? data['subdirectory'] as String : '',
      kind: data['kind'] == TaskKind.parse.name ? TaskKind.parse : TaskKind.download,
      title: data['title'] is String ? data['title'] as String : null,
      chapters: _chaptersFromJson(data['chapters']),
    );
    task
      ..savePath = data['savePath'] is String ? data['savePath'] as String : ''
      ..downloadedBytes = data['downloadedBytes'] is int ? data['downloadedBytes'] as int : 0
      ..totalBytes = data['totalBytes'] is int ? data['totalBytes'] as int : 0
      ..finished = data['finished'] == true
      ..stopped = data['stopped'] == true
      ..skipped = data['skipped'] == true
      ..failure = data['failure'] is String ? data['failure'] as String : null
      ..details = data['details'] is String ? data['details'] as String : null
      ..attempt = data['attempt'] is int ? data['attempt'] as int : 1
      ..phase = TaskPhase.finished;
    return task;
  }

  static Map<String, Object?> _chapterToJson(Chapter chapter) {
    return <String, Object?>{
      'title': chapter.title,
      'pageIndex': chapter.pageIndex,
      if (chapter.children.isNotEmpty)
        'children': <Object?>[for (final child in chapter.children) _chapterToJson(child)],
    };
  }

  static Chapter? _chapterFromJson(Map<String, dynamic> data) {
    final title = data['title'];
    if (title is! String) return null;
    return Chapter(
      title: title,
      pageIndex: data['pageIndex'] is int ? data['pageIndex'] as int : null,
      children: _chaptersFromJson(data['children']),
    );
  }

  static List<Chapter> _chaptersFromJson(Object? raw) {
    if (raw is! List) return const <Chapter>[];
    final result = <Chapter>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final chapter = _chapterFromJson(Map<String, dynamic>.from(item));
      if (chapter != null) result.add(chapter);
    }
    return result;
  }

  // ------------------------------------------------------------------ 修复

  static void _repair(DownloadTask task) {
    if (!task.finished) {
      // 上次退出时任务还没结束：不可能再有线程在跑，标记为中断
      task
        ..finished = true
        ..stopped = true
        ..failure = null
        ..details = '上次退出时任务未完成，文件未写入。可点“重新下载”。'
        ..phase = TaskPhase.finished;
    }
    final savePath = task.savePath;
    if (savePath.isNotEmpty &&
        task.kind == TaskKind.download &&
        !task.skipped &&
        task.failure == null &&
        savePath.startsWith('/') &&
        !File(savePath).existsSync()) {
      task.details = '${task.details == null ? '' : '${task.details}\n'}文件已不存在（可能被移动或删除）。';
    }
  }
}
