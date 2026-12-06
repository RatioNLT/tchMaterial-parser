/// 为 PDF 追加章节目录（书签）：增量更新写法。
///
/// 原文件字节完全不动，只追加新的书签对象、必要时的目录对象，以及一个带 `/Prev`
/// 的 xref 段。这样：
///   * 原有页面内容不会被重新编码，陌生结构也能保持原样；
///   * 平台自带的书签会保留，新书签接在它后面；
///   * 文件的加密与 owner 密码保持不变（新增字符串用原密钥按对象号加密）。
library;

import 'dart:typed_data';

import '../models.dart';
import 'pdf_crypt.dart';
import 'pdf_document.dart';
import 'pdf_types.dart';

/// 写入结果：新字节与实际追加的书签数量。
class BookmarkResult {
  const BookmarkResult(this.bytes, this.added);

  final Uint8List bytes;
  final int added;
}

class PdfBookmarkWriter {
  /// 给 [source] 追加 [chapters] 描述的目录；没有有效章节时原样返回。
  static BookmarkResult addBookmarks(Uint8List source, List<Chapter> chapters) {
    if (chapters.isEmpty) return BookmarkResult(source, 0);
    if (source.length < 5 || String.fromCharCodes(source, 0, 5) != '%PDF-') {
      throw PdfFormatException('不是有效的 PDF 文件');
    }

    final document = PdfDocumentData(source);
    if (document.crypt != null) {
      // Dart 端的 RC4/AES 解密还在与 pypdf 对齐中，先明确拒绝，避免写出损坏的书签
      throw PdfFormatException('加密 PDF 暂不支持写入书签（原文件已保留）');
    }
    final pages = document.pages();
    if (pages.isEmpty) throw PdfFormatException('PDF 没有可定位的页面');
    final crypt = document.crypt;

    final counter = <int>[document.maxObjectNumber + 1];
    int allocate() => counter[0]++;

    int? pageOf(Chapter chapter) {
      final index = chapter.pageIndex;
      if (index == null) return null;
      return (index >= 1 && index <= pages.length) ? index : null;
    }

    // 第一遍：分配对象号并建立父子关系；无页码且无子项的标题丢弃。
    List<_Node> build(List<Chapter> source) {
      final nodes = <_Node>[];
      for (final chapter in source) {
        final children = build(chapter.children);
        final page = pageOf(chapter);
        if (page == null && children.isEmpty) continue;
        nodes.add(_Node(
          chapter: chapter,
          page: page ?? _firstPageOf(children),
          children: children,
          action: page != null ? allocate() : null,
          item: allocate(),
        ));
      }
      return nodes;
    }

    final roots = build(chapters);
    final appended = <(int, Object?)>[];

    Uint8List encryptBytes(Uint8List data, int number) {
      return crypt == null ? data : crypt.encrypt(data, number, 0);
    }

    Uint8List titleBytes(Chapter chapter, int number) {
      final title = chapter.title.isEmpty ? '未知章节' : chapter.title;
      final data = Uint8List(2 + title.length * 2)..[0] = 0xFE;
      data[1] = 0xFF;
      for (var i = 0; i < title.length; i++) {
        final unit = title.codeUnitAt(i);
        data[2 + i * 2] = (unit >> 8) & 0xFF;
        data[3 + i * 2] = unit & 0xFF;
      }
      return encryptBytes(data, number);
    }

    void emit(_Node node, PdfRef parent, {PdfRef? previous, PdfRef? next}) {
      final item = <String, Object?>{
        'Title': titleBytes(node.chapter, node.item),
        'Parent': parent,
        'Count': node.children.length,
      };
      final action = node.action;
      if (action != null) {
        final pageRef = pages[node.page! - 1];
        appended.add((action, <String, Object?>{
          'D': <Object?>[pageRef, const PdfName('Fit')],
          'S': const PdfName('GoTo'),
        }));
        item['A'] = PdfRef(action, 0);
      }
      if (previous != null) item['Prev'] = previous;
      if (next != null) item['Next'] = next;
      if (node.children.isNotEmpty) {
        item['First'] = PdfRef(node.children.first.item, 0);
        item['Last'] = PdfRef(node.children.last.item, 0);
      }
      appended.add((node.item, item));

      // 兄弟节点必须串成双向链表，阅读器才会显示全部书签
      final siblings = node.children;
      for (var i = 0; i < siblings.length; i++) {
        emit(
          siblings[i],
          PdfRef(node.item, 0),
          previous: i > 0 ? PdfRef(siblings[i - 1].item, 0) : null,
          next: i + 1 < siblings.length ? PdfRef(siblings[i + 1].item, 0) : null,
        );
      }
    }

    final catalog = <String, Object?>{
      ...?document.readDictionary(document.rootRef!.number),
    };
    final existingOutlines = catalog['Outlines'];
    var catalogNumber = document.rootRef!.number;
    var outlinesNumber = allocate();

    if (existingOutlines is PdfRef) {
      // 平台自带书签：接在原目录末尾，而不是覆盖
      outlinesNumber = existingOutlines.number;
      final existing = <String, Object?>{
        ...?document.readDictionary(outlinesNumber),
      };
      final oldLast = existing['Last'];
      if (roots.isNotEmpty) {
        if (oldLast is PdfRef) {
          final oldLastDictionary = <String, Object?>{
            ...?document.readDictionary(oldLast.number),
          };
          oldLastDictionary['Next'] = PdfRef(roots.first.item, 0);
          appended.add((oldLast.number, _reencrypt(oldLastDictionary, oldLast.number, crypt)));
        }
        for (var i = 0; i < roots.length; i++) {
          emit(
            roots[i],
            PdfRef(outlinesNumber, 0),
            previous: i > 0
                ? PdfRef(roots[i - 1].item, 0)
                : (oldLast is PdfRef ? oldLast : null),
            next: i + 1 < roots.length ? PdfRef(roots[i + 1].item, 0) : null,
          );
        }
        existing['Last'] = PdfRef(roots.last.item, 0);
        existing.putIfAbsent('First', () => PdfRef(roots.first.item, 0));
        existing['Count'] = ((existing['Count'] as int?) ?? 0) + roots.length;
      }
      appended.insert(0, (outlinesNumber, existing));
      // 原目录对象被就地更新，Catalog 不需要重写
    } else {
      for (var i = 0; i < roots.length; i++) {
        emit(
          roots[i],
          PdfRef(outlinesNumber, 0),
          previous: i > 0 ? PdfRef(roots[i - 1].item, 0) : null,
          next: i + 1 < roots.length ? PdfRef(roots[i + 1].item, 0) : null,
        );
      }
      final outlines = <String, Object?>{
        'Type': const PdfName('Outlines'),
        'Count': roots.length,
      };
      if (roots.isNotEmpty) {
        outlines['First'] = PdfRef(roots.first.item, 0);
        outlines['Last'] = PdfRef(roots.last.item, 0);
      }
      appended.insert(0, (outlinesNumber, outlines));

      catalog['Outlines'] = PdfRef(outlinesNumber, 0);
      catalogNumber = allocate();
      appended.add((catalogNumber, catalog));
    }

    // ---- 追加写入
    final out = BytesBuilder(copy: false)..add(source);
    final lastByte = source[source.length - 1];
    if (lastByte != 0x0A && lastByte != 0x0D) out.addByte(0x0A);

    final offsets = <int, int>{};
    for (final (number, value) in appended) {
      offsets[number] = out.length;
      out.add(_ascii('$number 0 obj\n'));
      out.add(serialize(value));
      out.add(_ascii('\nendobj\n'));
    }

    final numbers = offsets.keys.toList()..sort();
    final xrefOffset = out.length;
    out.add(_ascii('xref\n0 1\n0000000000 65535 f \n'));
    var cursor = 0;
    while (cursor < numbers.length) {
      final runStart = numbers[cursor];
      var runEnd = cursor;
      while (runEnd + 1 < numbers.length && numbers[runEnd + 1] == numbers[runEnd] + 1) {
        runEnd++;
      }
      out.add(_ascii('$runStart ${runEnd - cursor + 1}\n'));
      for (var index = cursor; index <= runEnd; index++) {
        out.add(_ascii('${offsets[numbers[index]]!.toString().padLeft(10, '0')} 00000 n \n'));
      }
      cursor = runEnd + 1;
    }

    final trailer = <String, Object?>{
      'Size': numbers.last + 1,
      'Root': PdfRef(catalogNumber, 0),
    };
    final previous = document.previousXrefOffset;
    if (previous != null) trailer['Prev'] = previous;
    final info = document.trailer['Info'];
    if (info is PdfRef) trailer['Info'] = info;
    final id = document.trailer['ID'];
    if (id is List) trailer['ID'] = id;
    final encryptNumber = document.encryptObjectNumber;
    if (encryptNumber != null) trailer['Encrypt'] = PdfRef(encryptNumber, 0);

    out.add(_ascii('trailer\n'));
    out.add(serialize(trailer));
    out.add(_ascii('\nstartxref\n$xrefOffset\n%%EOF\n'));
    return BookmarkResult(out.takeBytes(), roots.length);
  }

  /// 重写既有对象时，把解密后的字符串按同一对象号重新加密。
  static Object? _reencrypt(Object? value, int number, PdfCrypt? crypt) {
    if (crypt == null) return value;
    if (value is Uint8List) return crypt.encrypt(value, number, 0);
    if (value is PdfStream) {
      return PdfStream(
        <String, Object?>{
          for (final entry in value.dictionary.entries)
            entry.key: entry.key == 'Length' ? entry.value : _reencrypt(entry.value, number, crypt),
        },
        crypt.encrypt(value.raw, number, 0),
      );
    }
    if (value is List) {
      return <Object?>[for (final item in value) _reencrypt(item, number, crypt)];
    }
    if (value is Map<String, Object?>) {
      return <String, Object?>{
        for (final entry in value.entries) entry.key: _reencrypt(entry.value, number, crypt),
      };
    }
    return value;
  }

  static int _firstPageOf(List<_Node> children) {
    for (final child in children) {
      if (child.page != null) return child.page!;
    }
    return 1;
  }
}

class _Node {
  _Node({
    required this.chapter,
    required this.page,
    required this.children,
    required this.action,
    required this.item,
  });

  final Chapter chapter;
  final int? page;
  final List<_Node> children;
  final int? action;
  final int item;
}

Uint8List _ascii(String text) {
  final bytes = Uint8List(text.length);
  for (var i = 0; i < text.length; i++) {
    bytes[i] = text.codeUnitAt(i) & 0xFF;
  }
  return bytes;
}
