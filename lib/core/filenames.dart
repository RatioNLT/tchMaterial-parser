/// 文件名安全化、批量任务路径分配与数据量格式化。
library;

import 'dart:io';

import 'models.dart';

/// Windows 禁止在文件名中使用半角 ? * : / 等；改为全角字符，尽量保留原标题读法。
const Map<String, String> _fullWidthReplacements = <String, String>{
  '<': '＜',
  '>': '＞',
  ':': '：',
  '"': '＂',
  '/': '／',
  '\\': '＼',
  '|': '｜',
  '?': '？',
  '*': '＊',
};

const Set<String> _windowsReservedNames = <String>{
  'CON', 'PRN', 'AUX', 'NUL',
  'COM0', 'COM1', 'COM2', 'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8', 'COM9',
  'LPT0', 'LPT1', 'LPT2', 'LPT3', 'LPT4', 'LPT5', 'LPT6', 'LPT7', 'LPT8', 'LPT9',
};

/// 将非法字符换成全角对应字符，并避开 Windows 保留设备名。
String sanitizeFilename(String filename) {
  final buffer = StringBuffer();
  for (final rune in filename.runes) {
    final char = String.fromCharCode(rune);
    if (rune < 0x20) {
      buffer.write('_');
    } else {
      buffer.write(_fullWidthReplacements[char] ?? char);
    }
  }
  var result = buffer.toString();
  while (result.endsWith(' ') || result.endsWith('.')) {
    result = result.substring(0, result.length - 1);
  }
  if (result.isEmpty) return 'download';

  final dot = result.lastIndexOf('.');
  final stem = dot > 0 ? result.substring(0, dot) : result;
  final extension = dot > 0 ? result.substring(dot) : '';
  if (_windowsReservedNames.contains(stem.toUpperCase())) {
    return '_$stem$extension';
  }
  return result;
}

/// 资源默认文件名：标题 + 格式。
String downloadFilename(ResourceInfo resource) {
  final title = resource.title.isEmpty ? 'download' : resource.title;
  return sanitizeFilename('$title.${resource.fileFormat}');
}

/// 以跨平台保守方式比较文件名，提前避开 Windows / macOS 上的大小写冲突。
String filenameKey(String filename) => filename.toLowerCase();

/// 在线程启动前为批量任务分配唯一目标路径，防止多个任务共用同一个 .tmp 文件。
List<String> allocateDownloadPaths(List<ResourceInfo> resources, String directory) {
  final baseNames = <String>[for (final resource in resources) downloadFilename(resource)];
  final counts = <String, int>{};
  for (final name in baseNames) {
    counts[filenameKey(name)] = (counts[filenameKey(name)] ?? 0) + 1;
  }

  final editionNames = <String>[];
  for (var i = 0; i < resources.length; i++) {
    var name = baseNames[i];
    final edition = resources[i].edition;
    // 人教版与北师大版同名课本时，优先用易读的版别前缀区分。
    if ((counts[filenameKey(name)] ?? 0) > 1 && edition != null && edition.isNotEmpty) {
      name = sanitizeFilename('[$edition] $name');
    }
    editionNames.add(name);
  }

  final reserved = <String>{};
  final allocated = <String>[];
  for (var i = 0; i < resources.length; i++) {
    final subdirectory = <String>[
      directory,
      for (final part in resources[i].relativeDir) sanitizeFilename(part),
    ].join(Platform.pathSeparator);
    var candidate = '$subdirectory${Platform.pathSeparator}${editionNames[i]}';

    final dot = candidate.lastIndexOf('.');
    final stem = dot > 0 ? candidate.substring(0, dot) : candidate;
    final extension = dot > 0 ? candidate.substring(dot) : '';

    var sequence = 2;
    // 已完整下载的同名文件保留原路径，由批次跳过；最终文件的 .tmp 可能属于另一个仍在运行的实例。
    while (reserved.contains(filenameKey(candidate)) || File('$candidate.tmp').existsSync()) {
      candidate = '$stem ($sequence)$extension';
      sequence++;
    }
    reserved.add(filenameKey(candidate));
    allocated.add(candidate);
  }
  return allocated;
}

/// 将字节数格式化为 KB / MB / GB。
String formatBytes(num size) {
  var value = size.toDouble();
  for (final unit in const <String>['字节', 'KB', 'MB', 'GB', 'TB']) {
    if (value < 1024.0) {
      return '${value.toStringAsFixed(1)} $unit';
    }
    value /= 1024.0;
  }
  return '${value.toStringAsFixed(1)} PB';
}
