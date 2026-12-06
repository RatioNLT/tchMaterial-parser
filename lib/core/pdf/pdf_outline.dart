/// 为 PDF 追加章节目录（书签）：增量更新写法。
///
/// 原文件字节完全不动，只追加新的 `/Outlines`、书签对象、新 Catalog 与一个带 `/Prev`
/// 的 xref 段。这样：
///   * 原有页面内容不会被重新编码，任何不识别的结构都保持原样；
///   * 文件的加密与 owner 密码保持不变（新增字符串用原密钥按新对象号加密）。
library;

import 'dart:typed_data';

import '../models.dart';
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
    final pages = document.pages();
    if (pages.isEmpty) throw PdfFormatException('PDF 没有可定位的页面');

    final counter = <int>[document.maxObjectNumber + 1];
    int allocate() => counter[0]++;

    int? pageOf(Chapter chapter) {
      final index = chapter.pageIndex;
      if (index == null) return null;
      return (index >= 1 && index <= pages.length) ? index : null;
    }

    // 第一遍：分配对象号，保留父子关系；无页码且无子项的标题丢弃。
    final roots = <_Node>[];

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

    roots.addAll(build(chapters));
    final outlinesNumber = allocate();

    final appended = <(int, Object?)>[];
    final added = roots.length;

    Uint8List encryptBytes(Uint8List data, int number) {
      final crypt = document.crypt;
      return crypt == null ? data : crypt.encrypt(data, number, 0);
    }

    Uint8List titleBytes(Chapter chapter, int number) {
      final title = chapter.title.isEmpty ? '未知章节' : chapter.title;
      // UTF-16BE + BOM，保证阅读器能正确显示中文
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
      final action = node.action;
      if (action != null) {
        final pageRef = pages[node.page! - 1];
        appended.add((action, <String, Object?>{
          'D': <Object?>[pageRef, const PdfName('Fit')],
          'S': const PdfName('GoTo'),
        }));
      }
      final item = <String, Object?>{
        'Title': titleBytes(node.chapter, node.item),
        'Parent': parent,
        'Count': node.children.length,
      };
      if (action != null) item['A'] = PdfRef(action, 0);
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

    final catalog = <String, Object?>{
      ...?document.readDictionary(document.rootRef!.number),
      'Outlines': PdfRef(outlinesNumber, 0),
    };
    final catalogNumber = allocate();
    appended.add((catalogNumber, catalog));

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

    final xrefOffset = out.length;
    out.add(_ascii('xref\n0 1\n0000000000 65535 f \n'));
    final numbers = offsets.keys.toList()..sort();
    var cursor = 0;
    while (cursor < numbers.length) {
      final start = numbers[cursor];
      var end = cursor;
      while (end + 1 < numbers.length && numbers[end + 1] == numbers[end] + 1) {
        end++;
      }
      final count = end - cursor + 1;
      out.add(_ascii('$start $count\n'));
      for (var i = cursor; i <= end; i++) {
        out.add(_ascii('${offsets[numbers[i]]!.toString().padLeft(10, '0')} 00000 n \n'));
      }
      cursor = end + 1;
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
    return BookmarkResult(out.takeBytes(), added);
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
