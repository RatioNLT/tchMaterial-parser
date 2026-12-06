/// PDF 文档读取：扫描对象、展开对象流、解密、遍历页面树、解析 trailer。
///
/// 全程在字节层面操作，不把整份文件转成字符串，避免几十 MB 的教材 PDF 占用翻倍内存。
library;

import 'dart:typed_data';

import 'pdf_crypt.dart';
import 'pdf_parser.dart';
import 'pdf_types.dart';

/// 直接对象在文件中的位置。
class ObjectSlice {
  ObjectSlice(this.number, this.generation, this.bodyStart, this.end);

  final int number;
  final int generation;
  final int bodyStart;
  final int end;
}

/// 只读的 PDF 文档视图，供书签写入使用。
class PdfDocumentData {
  PdfDocumentData(this.bytes) {
    _scanObjects();
    _findTrailer();
    _crypt = _loadCrypt();
    _decryptAll();
    _expandObjectStreams();
  }

  final Uint8List bytes;
  final Map<int, ObjectSlice> slices = <int, ObjectSlice>{};
  final Map<int, Object?> _cache = <int, Object?>{};
  final Map<int, Object?> _members = <int, Object?>{};
  final Map<int, int> _objectStarts = <int, int>{};

  PdfCrypt? _crypt;
  int? _encryptObjectNumber;
  Map<String, Object?> _trailer = <String, Object?>{};
  PdfRef? rootRef;

  PdfCrypt? get crypt => _crypt;
  int? get encryptObjectNumber => _encryptObjectNumber;
  Map<String, Object?> get trailer => _trailer;

  int get maxObjectNumber {
    var max = 0;
    for (final number in <int>[...slices.keys, ..._members.keys]) {
      if (number > max) max = number;
    }
    return max;
  }

  /// 对象流成员（不可直接按对象号写出，需要作为普通对象补写）。
  Iterable<int> get objectStreamMembers => _members.keys;

  /// 原始 startxref 位置，增量更新时作为 /Prev。
  int? get previousXrefOffset {
    final index = _lastIndexOf(_ascii('startxref'));
    if (index < 0) return null;
    final lexer = PdfLexer(bytes, index + 9);
    final token = lexer.peekToken();
    if (token == null || token.value is! int) return null;
    // 注意：peek 不会消耗，这里直接读数字
    final value = lexer.readObject();
    if (value is int && value > 0 && value < bytes.length) return value;
    return null;
  }

  Object? readObject(int number) {
    if (_members.containsKey(number)) return _members[number];
    if (_cache.containsKey(number)) return _cache[number];
    if (!slices.containsKey(number)) return null;
    _parseDirect(number);
    return _cache[number];
  }

  Map<String, Object?>? readDictionary(int number) {
    final value = readObject(number);
    if (value is Map<String, Object?>) return value;
    if (value is PdfStream) return value.dictionary;
    return null;
  }

  /// 页面对象引用，按页面树顺序（书签页码 1 起始）。
  List<PdfRef> pages() {
    final root = rootRef;
    if (root == null) throw PdfFormatException('无法定位文档目录（/Root）');
    final catalog = readDictionary(root.number);
    if (catalog == null) throw PdfFormatException('文档目录不可读');
    final pagesRef = catalog['Pages'];
    if (pagesRef is! PdfRef) throw PdfFormatException('文档缺少页面树');

    final result = <PdfRef>[];
    final seen = <PdfRef>{};

    void walk(PdfRef ref) {
      if (!seen.add(ref)) return;
      final node = readDictionary(ref.number);
      if (node == null) return;
      final kids = node['Kids'];
      if (kids is List && kids.isNotEmpty) {
        for (final kid in kids) {
          if (kid is PdfRef) walk(kid);
        }
      } else {
        result.add(ref);
      }
    }

    walk(pagesRef);
    return result;
  }

  // ------------------------------------------------------------------ 扫描

  void _scanObjects() {
    var index = 0;
    while (true) {
      final objIndex = _indexOf(_ascii('obj'), index);
      if (objIndex < 0) break;
      index = objIndex + 3;
      if (!_isTokenBoundary(objIndex + 3)) continue;
      final header = _readObjectHeader(objIndex);
      if (header == null) continue;
      _objectStarts[header.$1] = header.$2;
    }

    final starts = _objectStarts.entries.toList()..sort((a, b) => a.value.compareTo(b.value));
    for (var i = 0; i < starts.length; i++) {
      final start = starts[i].value;
      final number = starts[i].key;
      final end = i + 1 < starts.length ? starts[i + 1].value : bytes.length;
      final generation = _generationOf(start);
      if (generation == null) continue;
      slices[number] = ObjectSlice(number, generation, _bodyStartOf(start), end);
    }
  }

  /// 从 `obj` 关键字向前回溯 “编号 代号”。
  (int, int)? _readObjectHeader(int objIndex) {
    var cursor = objIndex - 1;
    while (cursor >= 0 && _isWhitespaceByte(bytes[cursor])) {
      cursor--;
    }
    final generationEnd = cursor + 1;
    while (cursor >= 0 && _isDigit(bytes[cursor])) {
      cursor--;
    }
    final generationStart = cursor + 1;
    if (generationStart >= generationEnd) return null;
    while (cursor >= 0 && _isWhitespaceByte(bytes[cursor])) {
      cursor--;
    }
    final numberEnd = cursor + 1;
    while (cursor >= 0 && _isDigit(bytes[cursor])) {
      cursor--;
    }
    final numberStart = cursor + 1;
    if (numberStart >= numberEnd) return null;
    final number = int.tryParse(String.fromCharCodes(bytes, numberStart, numberEnd));
    if (number == null) return null;
    return (number, numberStart);
  }

  int? _generationOf(int start) {
    var cursor = start;
    var seenDigits = 0;
    var generation = 0;
    while (cursor < bytes.length) {
      final byte = bytes[cursor];
      if (byte == 0x6F) break; // 'o'
      if (_isDigit(byte)) {
        generation = generation * 10 + (byte - 0x30);
        seenDigits++;
      } else if (!_isWhitespaceByte(byte)) {
        seenDigits = 0;
        generation = 0;
      }
      cursor++;
    }
    return seenDigits > 0 ? generation : null;
  }

  int _bodyStartOf(int start) {
    var cursor = start;
    while (cursor < bytes.length) {
      if (bytes[cursor] == 0x6F &&
          cursor + 2 < bytes.length &&
          bytes[cursor + 1] == 0x62 &&
          bytes[cursor + 2] == 0x6A) {
        return cursor + 3;
      }
      cursor++;
    }
    return start;
  }

  void _findTrailer() {
    // 增量更新会在文件尾部追加新的 trailer；取最后一个带 /Root 的才对应最新目录。
    var index = 0;
    while (true) {
      final trailerIndex = _indexOf(_ascii('trailer'), index);
      if (trailerIndex < 0) break;
      index = trailerIndex + 7;
      final lexer = PdfLexer(bytes, trailerIndex + 7);
      try {
        final value = lexer.readObject();
        if (value is Map<String, Object?>) {
          final root = value['Root'];
          if (root is PdfRef) {
            _trailer = value;
            rootRef = root;
          }
        }
      } on Exception {
        continue;
      }
    }
    if (rootRef != null) return;
    // 交叉引用流里也带 /Root
    for (final number in slices.keys) {
      final value = _parseUncached(number);
      final dictionary = value is PdfStream ? value.dictionary : value;
      if (dictionary is Map<String, Object?>) {
        final type = dictionary['Type'];
        if (type is PdfName && type.value == 'XRef') {
          _trailer = dictionary;
          final root = dictionary['Root'];
          if (root is PdfRef) {
            rootRef = root;
            return;
          }
        }
      }
    }
  }

  Object? _parseUncached(int number) {
    final slice = slices[number];
    if (slice == null) return null;
    final lexer = PdfLexer(bytes, slice.bodyStart);
    final value = lexer.readObject(_resolveLengthRef);
    lexer.skipWhitespace();
    if (_matchesKeyword(lexer.position, 'stream')) {
      var dataStart = lexer.position + 6;
      if (dataStart + 1 < bytes.length && bytes[dataStart] == 0x0D && bytes[dataStart + 1] == 0x0A) {
        dataStart += 2;
      } else if (dataStart < bytes.length && (bytes[dataStart] == 0x0A || bytes[dataStart] == 0x0D)) {
        dataStart += 1;
      }
      final dictionary = value is Map<String, Object?> ? value : <String, Object?>{};
      final declared = dictionary['Length'] is int ? dictionary['Length']! as int : null;
      final range = _streamRange(dataStart, slice.end, declared);
      return PdfStream(dictionary, Uint8List.sublistView(bytes, range.$1, range.$2));
    }
    return value;
  }

  int? _resolveLengthRef(PdfRef ref) {
    final value = readObject(ref.number);
    return value is int ? value : null;
  }

  void _parseDirect(int number) {
    final slice = slices[number];
    if (slice == null) return;
    try {
      _cache[number] = _decryptValue(_parseUncached(number), number, slice.generation);
    } on Exception {
      _cache[number] = null; // 损坏对象：调用方按原样处理
    }
  }

  /// 流数据区间：优先使用声明的 /Length，异常时回退到 endstream。
  (int, int) _streamRange(int start, int objectEnd, int? declared) {
    var limit = objectEnd;
    final endObj = _indexOf(_ascii('endobj'), start);
    final nextObj = _nextObjectStart(start);
    final marker = <int>[if (endObj >= 0) endObj, if (nextObj >= 0) nextObj].fold<int>(objectEnd, (a, b) => a < b ? a : b);
    if (marker > start) limit = marker;

    if (declared != null && declared >= 0 && start + declared <= limit) {
      return (start, start + declared);
    }
    final streamEnd = _indexOf(_ascii('endstream'), start);
    var end = streamEnd >= 0 && streamEnd < limit ? streamEnd : limit;
    if (end - 2 >= start && bytes[end - 2] == 0x0D && bytes[end - 1] == 0x0A) {
      end -= 2;
    } else if (end - 1 >= start && (bytes[end - 1] == 0x0A || bytes[end - 1] == 0x0D)) {
      end -= 1;
    }
    return (start, end);
  }

  int _nextObjectStart(int after) {
    final objIndex = _indexOf(_ascii('obj'), after);
    if (objIndex < 0) return -1;
    final header = _readObjectHeader(objIndex);
    return header?.$2 ?? -1;
  }

  // ------------------------------------------------------------------ 加密

  PdfCrypt? _loadCrypt() {
    final encryptIndex = _indexOf(_ascii('/Encrypt'));
    if (encryptIndex < 0) return null;
    final lexer = PdfLexer(bytes, encryptIndex + 8);
    final token = lexer.readObject();
    if (token is! PdfRef) throw PdfFormatException('加密字典引用不可读');
    final number = token.number;

    final value = _parseUncached(number);
    if (value is! Map<String, Object?>) throw PdfFormatException('加密字典不可读');

    Uint8List? id0;
    final idIndex = _indexOf(_ascii('/ID'));
    if (idIndex >= 0) {
      final idLexer = PdfLexer(bytes, idIndex + 3);
      final id = idLexer.readObject();
      if (id is List && id.isNotEmpty && id.first is Uint8List) {
        id0 = id.first! as Uint8List;
      }
    }

    _encryptObjectNumber = number;
    return buildCrypt(value, id0);
  }

  Object? _decryptValue(Object? value, int number, int generation) {
    final crypt = _crypt;
    if (crypt == null) return value;
    if (value is PdfStream) {
      final type = value.dictionary['Type'];
      if (type is PdfName && type.value == 'XRef') return value; // 交叉引用流永不加密
      final dictionary = <String, Object?>{};
      for (final entry in value.dictionary.entries) {
        dictionary[entry.key] =
            entry.key == 'Length' ? entry.value : _decryptValue(entry.value, number, generation);
      }
      return PdfStream(dictionary, crypt.decrypt(value.raw, number, generation));
    }
    if (value is Uint8List) return crypt.decrypt(value, number, generation);
    if (value is List) {
      return <Object?>[for (final item in value) _decryptValue(item, number, generation)];
    }
    if (value is Map<String, Object?>) {
      return <String, Object?>{
        for (final entry in value.entries) entry.key: _decryptValue(entry.value, number, generation),
      };
    }
    return value;
  }

  void _decryptAll() {
    for (final number in slices.keys.toList()) {
      if (number == _encryptObjectNumber) {
        _cache[number] = _parseUncached(number);
        continue;
      }
      _parseDirect(number);
    }
  }

  void _expandObjectStreams() {
    for (final number in slices.keys.toList()) {
      final value = _cache[number];
      if (value is! PdfStream) continue;
      final type = value.dictionary['Type'];
      if (type is! PdfName || type.value != 'ObjStm') continue;

      final body = _inflateTolerant(value.dictionary, value.raw);
      final first = value.dictionary['First'];
      final count = value.dictionary['N'];
      if (first is! int || count is! int || first < 0 || first > body.length) {
        throw PdfFormatException('对象流结构损坏');
      }
      final header = String.fromCharCodes(body, 0, first).trim().split(RegExp(r'\s+'));
      final pairs = <(int, int)>[];
      for (var i = 0; i + 1 < header.length && pairs.length < count; i += 2) {
        final objectNumber = int.tryParse(header[i]);
        final offset = int.tryParse(header[i + 1]);
        if (objectNumber == null || offset == null) break;
        pairs.add((objectNumber, offset));
      }
      for (final (objectNumber, offset) in pairs) {
        if (slices.containsKey(objectNumber) || _members.containsKey(objectNumber)) continue;
        final lexer = PdfLexer(body, first + offset);
        _members[objectNumber] = lexer.readObject();
      }
    }
  }

  /// 对象流解压：切片边界常常多出换行或空白，逐个候选重试，避免整份文件被判损坏。
  Uint8List _inflateTolerant(Map<String, Object?> dictionary, Uint8List raw) {
    var start = 0;
    var end = raw.length;
    while (start < end && (raw[start] == 0x0A || raw[start] == 0x0D || raw[start] == 0x20)) {
      start++;
    }
    for (var trimTail = 0; trimTail <= 4; trimTail++) {
      if (end - trimTail <= start) break;
      final candidate = Uint8List.sublistView(raw, start, end - trimTail);
      try {
        return inflateStream(dictionary, candidate);
      } on Exception {
        continue;
      }
    }
    // 最后再试一次原始切片，让错误信息指向真实原因
    return inflateStream(dictionary, raw);
  }

  // ------------------------------------------------------------------ 字节搜索

  int _indexOf(List<int> pattern, [int start = 0]) {
    final last = bytes.length - pattern.length;
    for (var i = start; i <= last; i++) {
      if (bytes[i] != pattern[0]) continue;
      var matched = true;
      for (var k = 1; k < pattern.length; k++) {
        if (bytes[i + k] != pattern[k]) {
          matched = false;
          break;
        }
      }
      if (matched) return i;
    }
    return -1;
  }

  int _lastIndexOf(List<int> pattern) {
    final last = bytes.length - pattern.length;
    for (var i = last; i >= 0; i--) {
      var matched = true;
      for (var k = 0; k < pattern.length; k++) {
        if (bytes[i + k] != pattern[k]) {
          matched = false;
          break;
        }
      }
      if (matched) return i;
    }
    return -1;
  }

  bool _matchesKeyword(int position, String keyword) {
    if (position + keyword.length > bytes.length) return false;
    for (var i = 0; i < keyword.length; i++) {
      if (bytes[position + i] != keyword.codeUnitAt(i)) return false;
    }
    return true;
  }

  bool _isTokenBoundary(int position) {
    if (position >= bytes.length) return true;
    final byte = bytes[position];
    return _isWhitespaceByte(byte) || byte == 0x2F || byte == 0x3C || byte == 0x5B ||
        byte == 0x28 || byte == 0x25 || byte == 0x3E || byte == 0x5D;
  }
}

bool _isWhitespaceByte(int byte) =>
    byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 || byte == 0x00 || byte == 0x0C;

bool _isDigit(int byte) => byte >= 0x30 && byte <= 0x39;

Uint8List _ascii(String text) {
  final bytes = Uint8List(text.length);
  for (var i = 0; i < text.length; i++) {
    bytes[i] = text.codeUnitAt(i) & 0xFF;
  }
  return bytes;
}
