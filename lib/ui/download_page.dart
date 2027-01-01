import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_state.dart';
import '../core/filenames.dart';
import '../core/models.dart';
import '../core/platform/platform_service.dart';

class DownloadPage extends StatefulWidget {
  const DownloadPage({super.key, required this.state});

  final AppState state;

  @override
  State<DownloadPage> createState() => _DownloadPageState();
}

class _DownloadPageState extends State<DownloadPage> {
  TaskGroup? _filter;
  bool _retrying = false;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.state.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final downloads = widget.state.downloads;
    final tasks = downloads.tasks.where((task) => _filter == null || task.group == _filter).toList();
    final active = downloads.tasks.where((task) => task.group == TaskGroup.active).length;
    final attention = downloads.tasks.where((task) => task.group == TaskGroup.attention).length;
    final complete = downloads.tasks.where((task) => task.group == TaskGroup.complete).length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('下载管理'),
        actions: <Widget>[
          if (active > 0)
            TextButton(onPressed: downloads.stopAll, child: const Text('停止全部')),
          if (attention > 0)
            TextButton(
              onPressed: _retrying
                  ? null
                  : () async {
                      setState(() => _retrying = true);
                      await downloads.retryFailed();
                      if (mounted) setState(() => _retrying = false);
                    },
              child: const Text('重试失败项'),
            ),
        ],
      ),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        downloads.statusText ?? '还没有下载任务',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    Text('${downloads.tasks.length} 项',
                        style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: downloads.overall <= 0 ? 0 : downloads.overall / 100,
                  minHeight: 4,
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: <Widget>[
                _chip(context, '全部 ${downloads.tasks.length}', null),
                _chip(context, '进行中 $active', TaskGroup.active),
                _chip(context, '需处理 $attention', TaskGroup.attention),
                _chip(context, '已完成 $complete', TaskGroup.complete),
                const SizedBox(width: 8),
                if (complete > 0)
                  TextButton.icon(
                    onPressed: downloads.clearCompleted,
                    icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                    label: const Text('清除已完成记录'),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: tasks.isEmpty
                ? Center(
                    child: Text(
                      '还没有下载任务\n在主界面勾选教材后点击“下载”\n任务记录会保留，重启后仍可查看与重试',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  )
                : ListView.separated(
                    itemCount: tasks.length,
                    separatorBuilder: (context, index) => const Divider(height: 1),
                    itemBuilder: (context, index) => _buildTask(tasks[index]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _chip(BuildContext context, String label, TaskGroup? group) {
    final selected = _filter == group;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        label: Text(label, style: const TextStyle(fontSize: 12)),
        selected: selected,
        onSelected: (_) => setState(() => _filter = group),
      ),
    );
  }

  Widget _buildTask(DownloadTask task) {
    final downloads = widget.state.downloads;
    final progress = task.progress;
    final failed = task.failure != null;
    final title = task.title ?? task.savePath.split('/').last;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                downloads.statusOf(task),
                style: TextStyle(
                  fontSize: 12,
                  color: failed
                      ? Theme.of(context).colorScheme.error
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: progress == null ? null : progress / 100,
                    minHeight: 5,
                    backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${downloads.progressText(task)} · ${downloads.sizeText(task)} · ${downloads.speedText(task)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          if (failed) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              task.failure!,
              style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.error),
            ),
          ],
          if (task.savePath.isNotEmpty) ...<Widget>[
            const SizedBox(height: 2),
            Text(
              task.savePath,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if (task.details != null && task.details!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 2),
            Text(
              task.details!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          ],
          Row(
            children: <Widget>[
              if (task.finished && TaskGroup.attention == task.group && task.kind == TaskKind.download)
                TextButton(onPressed: downloads.retryFailed, child: const Text('重新下载')),
              if (task.savePath.isNotEmpty && task.finished && task.failure == null)
                TextButton(
                  onPressed: () async {
                    final ok = await openFile(task.savePath);
                    if (!ok && mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('无法打开文件，请从文件管理器打开')),
                      );
                    }
                  },
                  child: const Text('打开文件'),
                ),
              TextButton(
                onPressed: () async {
                  final details = _detailsOf(task);
                  await Clipboard.setData(ClipboardData(text: details));
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('任务详情已复制')),
                    );
                  }
                },
                child: const Text('复制详情'),
              ),
              const Spacer(),
              if (task.finished)
                IconButton(
                  tooltip: '移除记录',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () => downloads.removeTask(task),
                ),
            ],
          ),
        ],
      ),
    );
  }

  String _detailsOf(DownloadTask task) {
    final downloads = widget.state.downloads;
    final lines = <String>[
      task.title ?? '',
      '状态：${downloads.statusOf(task)}',
    ];
    if (task.failure != null) {
      lines.add(task.failure!);
    } else if (task.stopped) {
      lines.add('任务已停止，未完成的临时文件已删除。重新下载将从头开始。');
    } else if (task.skipped) {
      lines.add('保存位置已有同名文件，本次未覆盖。');
    }
    lines.add('');
    if (task.savePath.isNotEmpty) lines.add('保存位置：${task.savePath}');
    lines.add('${task.kind == TaskKind.parse ? '页面' : '资源'}链接：${task.url}');
    if (task.attempt > 1) lines.add('下载次数：${task.attempt}');
    if (task.totalBytes > 0) {
      lines.add('大小：${formatBytes(task.downloadedBytes)} / ${formatBytes(task.totalBytes)}');
    }
    return widget.state.client.redact(lines.join('\n'));
  }
}
