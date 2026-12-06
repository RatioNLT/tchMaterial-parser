/// PDF 基础对象模型与序列化。
library;

import 'dart:typed_data';

/// 名称对象（`/Name`），与字符串区分。
class PdfName {
  const PdfName(this.value);

  final String value;

  @override
  bool operator ==(Object other) => other is PdfName && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => '/$value';
}

/// 间接引用（`12 0 R`）。
class PdfRef {
  const PdfRef(this.number, this.generation);

  final int number;
  final int generation;

  @override
  bool operator ==(Object other) =>
      other is PdfRef && other.number == number && other.generation == generation;

  @override
  int get hashCode => Object.hash(number, generation);

  @override
  String toString() => '$number $generation R';
}

/// 流对象：字典 + 原始（可能仍加密 / 压缩）数据。
class PdfStream {
  PdfStream(this.dictionary, this.raw);

  final Map<String, Object?> dictionary;
  final Uint8List raw;

  int? get declaredLength {
    final length = dictionary['Length'];
    return length is int ? length : null;
  }
}

/// PDF 结构不可解析或不受支持。
class PdfFormatException implements Exception {
  PdfFormatException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// PDF 需要打开密码；本工具只处理空用户口令的文件。
class PdfPasswordRequiredException extends PdfFormatException {
  PdfPasswordRequiredException(super.message);
}

/// 把对象序列化为 PDF 语法字节。
Uint8List serialize(Object? value) {
  final out = BytesBuilder(copy: false);
  _write(value, out);
  return out.takeBytes();
}

void _write(Object? value, BytesBuilder out) {
  if (value == null) {
    out.add(const <int>[0x6E, 0x75, 0x6C, 0x6C]); // null
  } else if (value is bool) {
    out.add(value ? const <int>[0x74, 0x72, 0x75, 0x65] : const <int>[0x66, 0x61, 0x6C, 0x73, 0x65]);
  } else if (value is PdfName) {
    out.add(const <int>[0x2F]);
    out.add(_latin1(value.value));
  } else if (value is int) {
    out.add(_latin1(value.toString()));
  } else if (value is double) {
    var text = value.toStringAsFixed(6);
    while (text.contains('.') && (text.endsWith('0') || text.endsWith('.'))) {
      text = text.substring(0, text.length - 1);
    }
    out.add(_latin1(text));
  } else if (value is Uint8List || value is List<int>) {
    _writeLiteral(value as List<int>, out);
  } else if (value is PdfRef) {
    out.add(_latin1('${value.number} ${value.generation} R'));
  } else if (value is List) {
    out.add(const <int>[0x5B]);
    for (var i = 0; i < value.length; i++) {
      if (i > 0) out.add(const <int>[0x20]);
      _write(value[i], out);
    }
    out.add(const <int>[0x5D]);
  } else if (value is Map) {
    out.add(const <int>[0x3C, 0x3C]);
    for (final entry in value.entries) {
      out.add(const <int>[0x0A, 0x2F]);
      out.add(_latin1(entry.key.toString()));
      out.add(const <int>[0x20]);
      _write(entry.value, out);
    }
    out.add(const <int>[0x0A, 0x3E, 0x3E]);
  } else {
    throw PdfFormatException('无法序列化的类型：${value.runtimeType}');
  }
}

void _writeLiteral(List<int> bytes, BytesBuilder out) {
  out.add(const <int>[0x28]); // (
  for (final byte in bytes) {
    if (byte == 0x28 || byte == 0x29 || byte == 0x5C) {
      out.add(const <int>[0x5C]);
      out.add(<int>[byte]);
    } else if (byte >= 32 && byte <= 126) {
      out.add(<int>[byte]);
    } else {
      out.add(_latin1('\\${byte.toRadixString(8).padLeft(3, '0')}'));
    }
  }
  out.add(const <int>[0x29]); // )
}

Uint8List _latin1(String text) {
  final bytes = Uint8List(text.length);
  for (var i = 0; i < text.length; i++) {
    bytes[i] = text.codeUnitAt(i) & 0xFF;
  }
  return bytes;
}

/// 按 Latin-1 解码字节，保留原始 code unit（PDF 名称与字符串用）。
String latin1Decode(List<int> bytes) {
  final buffer = StringBuffer();
  for (final byte in bytes) {
    buffer.writeCharCode(byte & 0xFF);
  }
  return buffer.toString();
}
