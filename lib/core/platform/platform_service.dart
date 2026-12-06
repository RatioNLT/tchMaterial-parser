/// 平台差异：默认下载目录、目录可写性检测、调用系统打开文件与申请“所有文件访问”。
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// 与 Kotlin 侧的通道；桌面平台不注册该方法，调用会退回 dart:io 实现。
const MethodChannel _channel = MethodChannel('tchmaterial/platform');

/// 下载子目录名，避免与其它应用的文件混在一起。
const String kDownloadSubdirectory = '教材下载';

/// 设备上可用的默认下载目录；Android 用公共“文档”目录，桌面用用户文档目录。
Future<String> defaultDownloadDirectory() async {
  if (Platform.isAndroid) {
    const candidates = <String>[
      '/storage/emulated/0/Documents',
      '/sdcard/Documents',
    ];
    for (final candidate in candidates) {
      if (await isWritableDirectory(candidate)) {
        return '$candidate${Platform.pathSeparator}$kDownloadSubdirectory';
      }
    }
    final fallback = await getExternalStorageDirectory();
    if (fallback != null) {
      return '${fallback.path}${Platform.pathSeparator}$kDownloadSubdirectory';
    }
  } else if (Platform.isWindows) {
    final documents = Platform.environment['USERPROFILE'];
    if (documents != null && documents.isNotEmpty) {
      final path = '$documents${Platform.pathSeparator}Documents${Platform.pathSeparator}$kDownloadSubdirectory';
      if (await isWritableDirectory('$documents${Platform.pathSeparator}Documents')) return path;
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

/// Android 11+ 需要“所有文件访问”才能写入公共文档目录。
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

/// 跳转到系统设置页，让用户授予“所有文件访问”。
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
