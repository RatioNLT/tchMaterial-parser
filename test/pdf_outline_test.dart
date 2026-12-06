import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tchmaterial_parser/core/models.dart';
import 'package:tchmaterial_parser/core/pdf/pdf_document.dart';
import 'package:tchmaterial_parser/core/pdf/pdf_outline.dart';
import 'package:tchmaterial_parser/core/pdf/pdf_types.dart';

Uint8List _fixture(String name) => File('test/fixtures/$name').readAsBytesSync();

List<Chapter> _chapters() => <Chapter>[
      Chapter(title: '第一单元 识字', pageIndex: 1, children: <Chapter>[
        Chapter(title: '1 春夏秋冬', pageIndex: 1),
        Chapter(title: '2 姓氏歌', pageIndex: 3),
      ]),
      Chapter(title: '第二单元', pageIndex: 5),
    ];

/// 展开 /Outlines，顺带校验 Parent / First / Last 关系；返回 (层级, 标题)。
List<(int, String)> readOutline(Uint8List bytes) {
  final document = PdfDocumentData(bytes);
  final catalog = document.readDictionary(document.rootRef!.number)!;
  final outlinesRef = catalog['Outlines'];
  if (outlinesRef is! PdfRef) return const <(int, String)>[];

  final root = document.readDictionary(outlinesRef.number)!;
  final result = <(int, String)>[];
  final visited = <int>{};

  PdfRef? cursor = root['First'] as PdfRef?;
  while (cursor != null) {
    expect(visited.add(cursor.number), isTrue, reason: '书签出现环');
    final item = document.readDictionary(cursor.number)!;
    expect(item['Parent'], outlinesRef);
    result.add((0, decodeTitle(item['Title'])));

    final count = item['Count'];
    expect(count, isA<int>());
    if ((count! as int) > 0) {
      PdfRef? kid = item['First'] as PdfRef?;
      expect(kid, isNotNull);
      while (kid != null) {
        final kidItem = document.readDictionary(kid.number)!;
        expect(kidItem['Parent'], cursor);
        result.add((1, decodeTitle(kidItem['Title'])));
        final action = kidItem['A'];
        expect(action, isA<PdfRef>());
        final actionDictionary = document.readDictionary((action! as PdfRef).number)!;
        expect(actionDictionary['S'], const PdfName('GoTo'));
        kid = kidItem['Next'] as PdfRef?;
      }
      expect(item['Last'], isNotNull);
    } else {
      expect(item['First'], isNull);
    }
    cursor = item['Next'] as PdfRef?;
  }
  return result;
}

String decodeTitle(Object? value) {
  final bytes = value! as Uint8List;
  expect(bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF, isTrue, reason: '应为 UTF-16BE + BOM');
  final units = <int>[];
  for (var i = 2; i + 1 < bytes.length; i += 2) {
    units.add((bytes[i] << 8) | bytes[i + 1]);
  }
  return String.fromCharCodes(units);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('增量更新写入书签', () {
    for (final name in <String>['plain.pdf', 'objstm.pdf']) {
      test('$name：原字节保留、书签正确、页面数不变、加密状态保持', () {
        final source = _fixture(name);
        final sourceDocument = PdfDocumentData(source);
        final pagesBefore = sourceDocument.pages().length;
        final wasEncrypted = sourceDocument.crypt != null;

        final result = PdfBookmarkWriter.addBookmarks(source, _chapters());
        final output = result.bytes;

        expect(output.length, greaterThan(source.length));
        expect(output.sublist(0, source.length), equals(source), reason: '增量更新不能改动原字节');
        expect(result.added, 2);

        final document = PdfDocumentData(output);
        expect(document.pages().length, pagesBefore);
        expect(document.crypt != null, wasEncrypted);
        expect(readOutline(output), <(int, String)>[
          (0, '第一单元 识字'),
          (1, '1 春夏秋冬'),
          (1, '2 姓氏歌'),
          (0, '第二单元'),
        ]);
      });
    }

    test('保留平台自带书签，并把新书签接在后面', () {
      final source = _fixture('with_bookmarks.pdf');
      final before = readOutline(source);
      expect(before.map((entry) => entry.$2).toList(),
          <String>['平台自带 第一章', '平台自带 1.1', '平台自带 第二章']);

      final output = PdfBookmarkWriter.addBookmarks(source, <Chapter>[
        Chapter(title: '新增目录', pageIndex: 4),
      ]).bytes;

      final after = readOutline(output);
      expect(after.map((entry) => entry.$2).toList(), <String>[
        '平台自带 第一章',
        '平台自带 1.1',
        '平台自带 第二章',
        '新增目录',
      ]);
      expect(output.sublist(0, source.length), equals(source));
    });

    test('没有章节时原样返回', () {
      final source = _fixture('plain.pdf');
      final result = PdfBookmarkWriter.addBookmarks(source, const <Chapter>[]);
      expect(result.bytes, same(source));
      expect(result.added, 0);
    });

    test('越界页码被跳过，无页码父标题只作分级容器', () {
      final source = _fixture('plain.pdf');
      final result = PdfBookmarkWriter.addBookmarks(source, <Chapter>[
        Chapter(title: '越界', pageIndex: 99),
        Chapter(title: '容器', children: <Chapter>[
          Chapter(title: '子项', pageIndex: 2),
        ]),
      ]);
      expect(readOutline(result.bytes), <(int, String)>[(0, '容器'), (1, '子项')]);
    });

    for (final name in <String>['aes128.pdf', 'aes256.pdf', 'rc4.pdf']) {
      test('$name：加密 PDF 暂不支持，明确拒绝而不是写坏文件', () {
        expect(
          () => PdfBookmarkWriter.addBookmarks(_fixture(name), _chapters()),
          throwsA(isA<PdfFormatException>()),
        );
      });
    }

    test('需要打开密码的 PDF 给出明确错误', () {
      final source = _fixture('user_password.pdf');
      expect(
        () => PdfBookmarkWriter.addBookmarks(source, _chapters()),
        throwsA(isA<PdfPasswordRequiredException>()),
      );
    });

    test('非 PDF 内容被拒绝', () {
      expect(
        () => PdfBookmarkWriter.addBookmarks(Uint8List.fromList('hello world'.codeUnits), _chapters()),
        throwsA(isA<PdfFormatException>()),
      );
    });

    test('重复写入保持可读（追加第二个增量段）', () {
      final source = _fixture('plain.pdf');
      final once = PdfBookmarkWriter.addBookmarks(source, _chapters()).bytes;
      final twice = PdfBookmarkWriter.addBookmarks(once, <Chapter>[
        Chapter(title: '后续目录', pageIndex: 2),
      ]).bytes;
      expect(twice.sublist(0, once.length), equals(once));
      expect(readOutline(twice).map((entry) => entry.$2).toList(), <String>[
        '第一单元 识字',
        '1 春夏秋冬',
        '2 姓氏歌',
        '第二单元',
        '后续目录',
      ]);
      expect(PdfDocumentData(twice).pages().length, 5);
    });
  });
}
