/// 平台差异：下载目录策略、SAF 目录选择、写出文件与调用系统打开。
///
/// Android 的策略（按用户要求）：
///   1. 首次启动就申请「所有文件访问」；
///   2. 有权限 → 直接写 /storage/emulated/0/Documents；
///   3. 用户自己改了位置 → 用 SAF 选择的目录；
///   4. 拒绝权限 → 通过 MediaStore 写 Download（不需要权限）。
library;

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

const MethodChannel _channel = MethodChannel('tchmaterial/platform');

/// 应用在所有目标位置下的子目录名。
const String kDownloadSubdirectory = 'Textbooks';

/// 下载目标的三种模式。
enum DownloadTarget { documents, saf, downloads }

/// 写出结果：展示给用户的最终位置。
class PublishResult {
  const PublishResult(this.location, {this.written = true});

  final String location;
  final bool written;
}

// ------------------------------------------------------------------ 默认目录

/// Android 上“所有文件访问”是否已授予。
Future<bool> hasAllFilesAccess() async {
  if (!Platform.isAndroid) return true;
  try {
    return await _channel.invokeMethod<bool>('hasAllFilesAccess') ?? false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return true;
  }
}

/// 跳到系统设置页申请“所有文件访问”。
Future<bool> requestAllFilesAccess() async {
  if (!Platform.isAndroid) return true;
  try {
    return await _channel.invokeMethod<bool>('requestAllFilesAccess') ?? false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

/// 公共文档目录（Android）或用户文档目录（桌面）。
Future<String> documentsDirectory() async {
  if (Platform.isAndroid) {
    const candidates = <String>['/storage/emulated/0/Documents', '/sdcard/Documents'];
    for (final candidate in candidates) {
      if (await isWritableDirectory(candidate)) {
        return '$candidate${Platform.pathSeparator}$kDownloadSubdirectory';
      }
    }
    final fallback = await getExternalStorageDirectory();
    return '${fallback?.path ?? (await getApplicationSupportDirectory()).path}'
        '${Platform.pathSeparator}$kDownloadSubdirectory';
  }
  if (Platform.isWindows) {
    final profile = Platform.environment['USERPROFILE'];
    if (profile != null && profile.isNotEmpty) {
      final documents = '$profile${Platform.pathSeparator}Documents';
      if (await isWritableDirectory(documents)) {
        return '$documents${Platform.pathSeparator}$kDownloadSubdirectory';
      }
    }
  } else {
    final home = Platform.environment['HOME'];
    if (home != null && home.isNotEmpty) {
      final documents = '$home/Documents';
      if (await isWritableDirectory(documents)) {
        return '$documents/$kDownloadSubdirectory';
      }
      if (await isWritableDirectory(home)) {
        return '$home/Downloads/$kDownloadSubdirectory';
      }
    }
  }
  final support = await getApplicationSupportDirectory();
  return '${support.path}${Platform.pathSeparator}$kDownloadSubdirectory';
}

/// 目录是否存在且可写（实际建一个临时文件再删掉）。
Future<bool> isWritableDirectory(String path) async {
  final directory = Directory(path);
  try {
    if (!directory.existsSync()) {
      await directory.create(recursive: true);
    }
    final probe = File('$path${Platform.pathSeparator}.write_probe');
    await probe.writeAsString('probe', flush: true);
    await probe.delete();
    return true;
  } on FileSystemException {
    return false;
  }
}

// ------------------------------------------------------------------ SAF

/// 打开系统目录选择器；返回持久化的目录 URI，取消时返回 null。
Future<String?> pickDirectory() async {
  if (!Platform.isAndroid) return null;
  try {
    final uri = await _channel.invokeMethod<String>('pickDirectory');
    if (uri == null) return null;
    await _channel.invokeMethod<bool>('persistDirectory', <String, String>{'uri': uri});
    return uri;
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}

/// 把临时文件发布到目标位置。
Future<PublishResult> publishFile({
  required String sourcePath,
  required String fileName,
  required DownloadTarget target,
  String? directoryOverride,
  String? subdirectory,
  String? treeUri,
}) async {
  if (target == DownloadTarget.documents) {
    // 有“所有文件访问”或桌面端自选目录时直接用文件 API，避免额外的原生往返
    final directory = directoryOverride ?? await documentsDirectory();
    final destination = Directory(directory)..createSync(recursive: true);
    final target_ = File('${destination.path}${Platform.pathSeparator}$fileName');
    await File(sourcePath).copy(target_.path);
    return PublishResult(target_.path);
  }
  try {
    final location = await _channel.invokeMethod<String>('publishFile', <String, String>{
      'sourcePath': sourcePath,
      'fileName': fileName,
      'mode': target == DownloadTarget.saf ? 'saf' : 'downloads',
      if (subdirectory != null) 'subdirectory': subdirectory,
      if (treeUri != null) 'treeUri': treeUri,
    });
    return PublishResult(location ?? fileName, written: location != null);
  } on PlatformException catch (error) {
    throw FileSystemException(error.message ?? '无法写入所选位置');
  } on MissingPluginException {
    throw FileSystemException('当前平台不支持该写入方式');
  }
}

/// 桌面端用系统目录选择器；Android 返回 null（改用 SAF）。
Future<String?> pickDirectoryDialog() async {
  if (Platform.isAndroid) return null;
  try {
    return await getDirectoryPath();
  } on Exception {
    return null;
  }
}

// ------------------------------------------------------------------ 打开

/// 用系统默认程序打开文件（Android 通过 FileProvider 交给浏览器 / 阅读器）。
Future<bool> openFile(String path) async {
  try {
    if (Platform.isAndroid) {
      return await _channel.invokeMethod<bool>('openFile', <String, String>{'path': path}) ?? false;
    }
    if (Platform.isWindows) {
      await Process.run('cmd', <String>['/c', 'start', '', path]);
      return true;
    }
    await Process.run('xdg-open', <String>[path]);
    return true;
  } on Exception {
    return false;
  }
}

/// 在文件管理器中显示文件所在目录。
Future<bool> openDirectory(String path) async {
  try {
    if (Platform.isAndroid) {
      return await _channel.invokeMethod<bool>('openDirectory', <String, String>{'path': path}) ?? false;
    }
    if (Platform.isWindows) {
      await Process.run('explorer', <String>[path]);
      return true;
    }
    await Process.run('xdg-open', <String>[path]);
    return true;
  } on Exception {
    return false;
  }
}
