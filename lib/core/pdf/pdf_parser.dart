/// PDF 词法解析：把对象语法解析为 Dart 结构，并提供 Flate 解压。
library;

import 'dart:io';
import 'dart:typed_data';

import 'pdf_types.dart';

const int _chSpace = 0x20;
const int _chLF = 0x0A;
const int _chCR = 0x0D;
const int _chTab = 0x09;

/// 空白与分隔符，用于切分记号。
bool _isWhitespace(int byte) =>
    byte == _chSpace || byte == _chLF || byte == _chCR || byte == _chTab || byte == 0 || byte == 0x0C;

bool _isDelimiter(int byte) =>
    byte == 0x28 || // (
    byte == 0x29 || // )
    byte == 0x3C || // <
    byte == 0x3E || // >
    byte == 0x5B || // [
    byte == 0x5D || // ]
    byte == 0x7B || // {
    byte == 0x7D || // }
    byte == 0x2F || // /
    byte == 0x25; // %

/// 解析失败时抛出，调用方可回退到“损坏对象原样复制”。
class PdfLexerException implements Exception {
  PdfLexerException(this.message);

  final String message;

  @override
  String toString() => message;
}

class PdfToken {
  const PdfToken(this.kind, [this.value]);

  final String kind;
  final Object? value;
}

class PdfLexer {
  PdfLexer(this.data, [this.position = 0]);

  final Uint8List data;
  int position;

  void skipWhitespace() {
    while (position < data.length) {
      final byte = data[position];
      if (_isWhitespace(byte)) {
        position++;
      } else if (byte == 0x25) {
        // 注释直到行尾
        while (position < data.length && data[position] != _chLF && data[position] != _chCR) {
          position++;
        }
      } else {
        return;
      }
    }
  }

  PdfToken? peekToken() {
    final saved = position;
    try {
      return _nextToken();
    } on PdfLexerException {
      return null;
    } on RangeError {
      return null;
    } finally {
      position = saved;
    }
  }

  PdfToken _nextToken() {
    skipWhitespace();
    if (position >= data.length) throw PdfLexerException('意外的文件结尾');
    final byte = data[position];

    if (byte == 0x28) return PdfToken('string', _readLiteralString());
    if (byte == 0x3C) {
      if (position + 1 < data.length && data[position + 1] == 0x3C) {
        position += 2;
        return const PdfToken('<<');
      }
      return PdfToken('string', _readHexString());
    }
    if (byte == 0x3E && position + 1 < data.length && data[position + 1] == 0x3E) {
      position += 2;
      return const PdfToken('>>');
    }
    if (byte == 0x5B) {
      position++;
      return const PdfToken('[');
    }
    if (byte == 0x5D) {
      position++;
      return const PdfToken(']');
    }
    if (byte == 0x2F) {
      position++;
      final start = position;
      while (position < data.length &&
          !_isWhitespace(data[position]) &&
          !_isDelimiter(data[position])) {
        position++;
      }
      return PdfToken('name', PdfName(_decodeName(data.sublist(start, position))));
    }
    if (byte == 0x2B || byte == 0x2D || byte == 0x2E || (byte >= 0x30 && byte <= 0x39)) {
      final start = position;
      while (position < data.length &&
          (data[position] == 0x2B ||
              data[position] == 0x2D ||
              data[position] == 0x2E ||
              (data[position] >= 0x30 && data[position] <= 0x39))) {
        position++;
      }
      final text = latin1Decode(data.sublist(start, position));
      final asInt = int.tryParse(text);
      if (asInt != null) return PdfToken('number', asInt);
      final asDouble = double.tryParse(text);
      if (asDouble != null) return PdfToken('number', asDouble);
      throw PdfLexerException('非法数字：$text');
    }

    final start = position;
    while (position < data.length && !_isWhitespace(data[position]) && !_isDelimiter(data[position])) {
      position++;
    }
    if (start == position) throw PdfLexerException('偏移 $position 处出现无法识别的字节');
    return PdfToken('keyword', latin1Decode(data.sublist(start, position)));
  }

  Uint8List _readLiteralString() {
    position++; // 跳过 (
    final out = BytesBuilder(copy: false);
    var depth = 1;
    while (position < data.length) {
      final byte = data[position++];
      if (byte == 0x5C) {
        if (position >= data.length) break;
        final escaped = data[position++];
        switch (escaped) {
          case 0x6E:
            out.addByte(0x0A);
          case 0x72:
            out.addByte(0x0D);
          case 0x74:
            out.addByte(0x09);
          case 0x62:
            out.addByte(0x08);
          case 0x66:
            out.addByte(0x0C);
          case 0x28:
          case 0x29:
          case 0x5C:
            out.addByte(escaped);
          case _chLF:
          case _chCR:
            if (escaped == _chCR && position < data.length && data[position] == _chLF) position++;
          default:
            if (escaped >= 0x30 && escaped <= 0x37) {
              var value = escaped - 0x30;
              for (var i = 0; i < 2 && position < data.length; i++) {
                final next = data[position];
                if (next < 0x30 || next > 0x37) break;
                value = value * 8 + (next - 0x30);
                position++;
              }
              out.addByte(value & 0xFF);
            } else {
              out.addByte(escaped);
            }
        }
      } else if (byte == 0x28) {
        depth++;
        out.addByte(byte);
      } else if (byte == 0x29) {
        depth--;
        if (depth == 0) return out.takeBytes();
        out.addByte(byte);
      } else {
        out.addByte(byte);
      }
    }
    throw PdfLexerException('字符串未闭合');
  }

  Uint8List _readHexString() {
    position++; // 跳过 <
    final digits = <int>[];
    while (position < data.length) {
      final byte = data[position++];
      if (byte == 0x3E) break;
      if (_isWhitespace(byte)) continue;
      final value = _hexValue(byte);
      if (value < 0) throw PdfLexerException('十六进制字符串含非法字符');
      digits.add(value);
    }
    if (digits.length.isOdd) digits.add(0);
    final bytes = Uint8List(digits.length ~/ 2);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = (digits[i * 2] << 4) | digits[i * 2 + 1];
    }
    return bytes;
  }

  static int _hexValue(int byte) {
    if (byte >= 0x30 && byte <= 0x39) return byte - 0x30;
    if (byte >= 0x41 && byte <= 0x46) return byte - 0x41 + 10;
    if (byte >= 0x61 && byte <= 0x66) return byte - 0x61 + 10;
    return -1;
  }

  static String _decodeName(Uint8List raw) {
    // #xx 转义
    final out = BytesBuilder(copy: false);
    for (var i = 0; i < raw.length; i++) {
      if (raw[i] == 0x23 && i + 2 < raw.length) {
        final high = _hexValue(raw[i + 1]);
        final low = _hexValue(raw[i + 2]);
        if (high >= 0 && low >= 0) {
          out.addByte((high << 4) | low);
          i += 2;
          continue;
        }
      }
      out.addByte(raw[i]);
    }
    return latin1Decode(out.takeBytes());
  }

  /// 读取一个完整对象；[resolveLength] 用于把 `/Length 3 0 R` 解析成实际长度。
  Object? readObject([int? Function(PdfRef ref)? resolveLength]) {
    final token = _nextToken();
    return _valueFromToken(token, resolveLength);
  }

  Object? _valueFromToken(PdfToken token, int? Function(PdfRef ref)? resolveLength) {
    switch (token.kind) {
      case 'string':
        return token.value;
      case 'name':
      case 'number':
        if (token.kind == 'number' && token.value is int) {
          final save = position;
          final second = peekToken();
          if (second != null && second.kind == 'number' && second.value is int) {
            _nextToken();
            final third = peekToken();
            if (third != null && third.kind == 'keyword' && third.value == 'R') {
              _nextToken();
              return PdfRef(token.value! as int, second.value! as int);
            }
          }
          position = save;
        }
        return token.value;
      case '[':
        final list = <Object?>[];
        while (true) {
          final next = peekToken();
          if (next == null) throw PdfLexerException('数组未闭合');
          if (next.kind == ']') {
            _nextToken();
            return list;
          }
          list.add(_valueFromToken(_nextToken(), resolveLength));
        }
      case '<<':
        final map = <String, Object?>{};
        while (true) {
          final next = peekToken();
          if (next == null) throw PdfLexerException('字典未闭合');
          if (next.kind == '>>') {
            _nextToken();
            return map;
          }
          final key = _nextToken();
          if (key.kind != 'name') throw PdfLexerException('字典键必须是名称');
          final value = _nextToken();
          Object? parsed;
          if (key.value is PdfName && (key.value! as PdfName).value == 'Length' && resolveLength != null) {
            if (value.kind == 'number' && value.value is int) {
              final save = position;
              final second = peekToken();
              if (second != null && second.kind == 'number') {
                _nextToken();
                final third = peekToken();
                if (third != null && third.kind == 'keyword' && third.value == 'R') {
                  _nextToken();
                  parsed = resolveLength(PdfRef(value.value! as int, second.value! as int));
                } else {
                  position = save;
                }
              } else {
                position = save;
              }
              parsed ??= value.value;
            } else {
              parsed = _valueFromToken(value, resolveLength);
            }
          } else {
            parsed = _valueFromToken(value, resolveLength);
          }
          map[(key.value! as PdfName).value] = parsed;
        }
      case 'keyword':
        switch (token.value) {
          case 'true':
            return true;
          case 'false':
            return false;
          case 'null':
            return null;
        }
        throw PdfLexerException('意外的关键字：${token.value}');
      default:
        throw PdfLexerException('无法解析的记号：${token.kind}');
    }
  }
}

/// 解开对象流的过滤器链（只支持对象流允许的无损编码）。
Uint8List inflateStream(Map<String, Object?> dictionary, Uint8List raw) {
  final filter = dictionary['Filter'];
  final filters = filter is List ? filter : (filter == null ? const <Object?>[] : <Object?>[filter]);
  var data = raw;
  for (final entry in filters) {
    final name = entry is PdfName ? entry.value : entry.toString();
    switch (name) {
      case 'FlateDecode':
      case 'Fl':
        try {
          data = Uint8List.fromList(ZLibCodec().decode(data));
        } on FormatException catch (error) {
          // 加密未正确解开或数据损坏时，zlib 会直接抛 FormatException
          throw PdfFormatException('对象流解压失败：${error.message}');
        }
      case 'ASCIIHexDecode':
      case 'AHx':
        data = _asciiHexDecode(data);
      default:
        throw PdfFormatException('不支持的对象流编码：$name');
    }
  }
  return data;
}

Uint8List _asciiHexDecode(Uint8List data) {
  final digits = <int>[];
  for (final byte in data) {
    if (byte == 0x3E) break;
    if (_isWhitespace(byte)) continue;
    final value = PdfLexer._hexValue(byte);
    if (value < 0) throw PdfFormatException('对象流中的十六进制数据非法');
    digits.add(value);
  }
  if (digits.length.isOdd) digits.add(0);
  final bytes = Uint8List(digits.length ~/ 2);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = (digits[i * 2] << 4) | digits[i * 2 + 1];
  }
  return bytes;
}
