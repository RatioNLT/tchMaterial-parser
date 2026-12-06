import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tchmaterial_parser/core/filenames.dart';
import 'package:tchmaterial_parser/core/models.dart';

void main() {
  group('sanitizeFilename', () {
    test('非法字符换成全角', () {
      expect(sanitizeFilename('a/b\\c:d*e?f"g<h>i|j'), 'a／b＼c：d＊e？f＂g＜h＞i｜j');
    });

    test('去掉结尾的空格与点', () {
      expect(sanitizeFilename('书名 .  '), '书名');
    });

    test('控制字符换成下划线', () {
      expect(sanitizeFilename('a\u0001b'), 'a_b');
    });

    test('空名回退为 download', () {
      expect(sanitizeFilename('   '), 'download');
    });

    test('Windows 保留名加前缀', () {
      expect(sanitizeFilename('CON.pdf'), '_CON.pdf');
      expect(sanitizeFilename('lpt1'), '_lpt1');
      expect(sanitizeFilename('CONSOLE.pdf'), 'CONSOLE.pdf');
    });
  });

  group('downloadFilename', () {
    test('标题 + 格式并安全化', () {
      const resource = ResourceInfo(
        title: '义务教育教科书·语文 八年级 上册',
        url: 'https://example.com/a.pdf',
        fileFormat: 'pdf',
      );
      expect(downloadFilename(resource), '义务教育教科书·语文 八年级 上册.pdf');
    });
  });

  group('allocateDownloadPaths', () {
    late Directory root;

    setUp(() {
      root = Directory.systemTemp.createTempSync('tch_materials_');
    });

    tearDown(() {
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    test('按学段/学科/版别创建子目录', () {
      const resource = ResourceInfo(
        title: '语文 八年级 上册',
        url: 'https://example.com/a.pdf',
        fileFormat: 'pdf',
        relativeDir: <String>['初中', '语文', '人教版'],
      );
      final paths = allocateDownloadPaths(<ResourceInfo>[resource], root.path);
      expect(paths, hasLength(1));
      expect(paths.first, contains('初中${Platform.pathSeparator}语文${Platform.pathSeparator}人教版'));
      expect(paths.first, endsWith('语文 八年级 上册.pdf'));
    });

    test('同名资源用版别前缀区分', () {
      const a = ResourceInfo(
        title: '英语 必修 第三册',
        url: 'https://example.com/a.pdf',
        fileFormat: 'pdf',
        edition: '人教版',
      );
      const b = ResourceInfo(
        title: '英语 必修 第三册',
        url: 'https://example.com/b.pdf',
        fileFormat: 'pdf',
        edition: '北师大版',
      );
      final paths = allocateDownloadPaths(<ResourceInfo>[a, b], root.path);
      expect(paths[0], endsWith('[人教版] 英语 必修 第三册.pdf'));
      expect(paths[1], endsWith('[北师大版] 英语 必修 第三册.pdf'));
    });

    test('同名但没有版别时追加序号', () {
      const a = ResourceInfo(title: '同名', url: 'https://example.com/a.pdf', fileFormat: 'pdf');
      const b = ResourceInfo(title: '同名', url: 'https://example.com/b.pdf', fileFormat: 'pdf');
      final paths = allocateDownloadPaths(<ResourceInfo>[a, b], root.path);
      expect(paths[0], endsWith('同名.pdf'));
      expect(paths[1], endsWith('同名 (2).pdf'));
    });

    test('已有的 .tmp 文件会被避开（可能是另一个实例在下载）', () {
      const a = ResourceInfo(title: '课本', url: 'https://example.com/a.pdf', fileFormat: 'pdf');
      final reused = '${root.path}${Platform.pathSeparator}课本.pdf';
      File('$reused.tmp').writeAsStringSync('partial');
      final paths = allocateDownloadPaths(<ResourceInfo>[a], root.path);
      expect(paths.first, endsWith('课本 (2).pdf'));
    });
  });

  group('formatBytes', () {
    test('按 1024 进制换算', () {
      expect(formatBytes(0), '0.0 字节');
      expect(formatBytes(2048), '2.0 KB');
      expect(formatBytes(5 * 1024 * 1024), '5.0 MB');
    });
  });
}
