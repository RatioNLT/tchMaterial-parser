/// 与平台数据一一对应的模型：资源、章节、下载任务。
library;

/// 教材章节目录节点；[pageIndex] 为 1 起始的页码，空表示无法定位。
class Chapter {
  Chapter({required this.title, this.pageIndex, List<Chapter>? children})
      : children = children ?? const <Chapter>[];

  final String title;
  final int? pageIndex;
  final List<Chapter> children;

  bool get hasChildren => children.isNotEmpty;
}

/// 单个可下载资源：直链、格式、标题与所属分类。
class ResourceInfo {
  const ResourceInfo({
    required this.title,
    required this.url,
    required this.fileFormat,
    this.chapters = const <Chapter>[],
    this.edition,
    this.relativeDir = const <String>[],
  });

  final String title;
  final String url;
  final String fileFormat;
  final List<Chapter> chapters;

  /// 教材版别，例如 “人教版”，同名资源用于前缀区分。
  final String? edition;

  /// 按资源树层级的分类子目录（学段 / 学科 / 版别）。
  final List<String> relativeDir;
}

/// 任务阶段，与界面展示文案一致。
enum TaskPhase { queued, connecting, downloading, bookmarking, finished }

/// 下载任务状态；由下载管理器在隔离的任务对象上更新，界面按帧读取。
class DownloadTask {
  DownloadTask({
    required this.url,
    required this.fileName,
    this.subdirectory = '',
    this.kind = TaskKind.download,
    this.chapters = const <Chapter>[],
    this.title,
  });

  final String url;
  final String fileName;

  /// 分类子目录（学段/学科/版别），发布到 SAF 或 Download 时使用。
  final String subdirectory;
  final TaskKind kind;
  final List<Chapter> chapters;

  /// 展示用名称；下载任务默认取文件名，解析任务为固定文案。
  final String? title;

  /// 最终保存位置，发布成功后回填。
  String savePath = '';

  int downloadedBytes = 0;
  int totalBytes = 0;
  TaskPhase phase = TaskPhase.queued;
  bool finished = false;
  bool stopped = false;
  bool skipped = false;
  String? failure;
  String? details;
  double bytesPerSecond = 0;
  int attempt = 1;
  DateTime? lastReceived;

  /// 任务组：进行中 / 需处理 / 已完成，供下载管理筛选。
  TaskGroup get group {
    if (!finished) return TaskGroup.active;
    if (failure != null || stopped) return TaskGroup.attention;
    return TaskGroup.complete;
  }

  double? get progress {
    if (kind == TaskKind.parse) return null;
    if (skipped) return null;
    if (totalBytes <= 0) return null;
    final value = downloadedBytes * 100 / totalBytes;
    return value > 100 ? 100 : value;
  }
}

enum TaskKind { download, parse }

enum TaskGroup { active, attention, complete }
