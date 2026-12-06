/// PDF 标准安全处理器：RC4-40/128、AES-128（V4）与 AES-256（V5）。
///
/// 只处理空用户口令的文件（平台教材都属这一类）：密钥可自行推导，
/// 因此增量更新时可以用原密钥加密新增的字符串，owner 密码保护不受影响。
library;

import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/block/aes.dart' show AESEngine;
import 'package:pointycastle/api.dart' show KeyParameter;

import 'pdf_types.dart';

/// PDF 口令填充串（ISO 32000-1 附录 D）。
const List<int> _passwordPadding = <int>[
  0x28, 0xBF, 0x4E, 0x5E, 0x4E, 0x75, 0x8A, 0x41,
  0x64, 0x00, 0x4E, 0x56, 0xFF, 0xFA, 0x01, 0x08,
  0x2E, 0x2E, 0x00, 0xB6, 0xD0, 0x68, 0x3E, 0x80,
  0x2F, 0x0C, 0xA9, 0xFE, 0x64, 0x53, 0x69, 0x7A,
];

/// 解出的加密参数。
class PdfCrypt {
  PdfCrypt({
    required this.fileKey,
    required this.version,
    required this.revision,
    required this.method,
  });

  final Uint8List fileKey;
  final int version;
  final int revision;

  /// `RC4` / `AESV2` / `AESV3` / `Identity`
  final String method;

  Uint8List _objectKey(int number, int generation) {
    final numGen = Uint8List(5)
      ..[0] = number & 0xFF
      ..[1] = (number >> 8) & 0xFF
      ..[2] = (number >> 16) & 0xFF
      ..[3] = generation & 0xFF
      ..[4] = (generation >> 8) & 0xFF;
    if (version < 4) {
      final digest = md5.convert(<int>[...fileKey, ...numGen]).bytes;
      final length = (fileKey.length + 5).clamp(5, 16);
      return Uint8List.fromList(digest.sublist(0, length));
    }
    final salt = method == 'AESV2' ? const <int>[0x73, 0x41, 0x6C, 0x54] : const <int>[]; // sAlT
    return Uint8List.fromList(md5.convert(<int>[...fileKey, ...numGen, ...salt]).bytes);
  }

  /// 解密字符串或流数据。
  Uint8List decrypt(Uint8List data, int number, int generation) {
    if (method == 'Identity' || data.isEmpty) return data;
    if (version == 5) return _aesDecrypt(fileKey, data);
    final key = _objectKey(number, generation);
    if (method == 'AESV2') return _aesDecrypt(key, data);
    return rc4(key, data);
  }

  /// 加密新增的字符串或流（增量更新时使用，密钥与算法同原文件）。
  Uint8List encrypt(Uint8List data, int number, int generation) {
    if (method == 'Identity') return data;
    if (version == 5) return _aesEncrypt(fileKey, data);
    final key = _objectKey(number, generation);
    if (method == 'AESV2') return _aesEncrypt(key, data);
    return rc4(key, data);
  }
}

/// RC4 流加密。
Uint8List rc4(List<int> key, List<int> data) {
  final s = List<int>.generate(256, (i) => i);
  var j = 0;
  for (var i = 0; i < 256; i++) {
    j = (j + s[i] + key[i % key.length]) & 0xFF;
    final tmp = s[i];
    s[i] = s[j];
    s[j] = tmp;
  }
  final out = Uint8List(data.length);
  var i = 0;
  j = 0;
  for (var k = 0; k < data.length; k++) {
    i = (i + 1) & 0xFF;
    j = (j + s[i]) & 0xFF;
    final tmp = s[i];
    s[i] = s[j];
    s[j] = tmp;
    out[k] = data[k] ^ s[(s[i] + s[j]) & 0xFF];
  }
  return out;
}

Uint8List _aesDecrypt(List<int> key, Uint8List data) {
  if (data.length < 16 || (data.length - 16) % 16 != 0) {
    throw PdfFormatException('加密数据的长度不是 16 的倍数');
  }
  final iv = data.sublist(0, 16);
  final body = data.sublist(16);
  final engine = AESEngine()..init(false, KeyParameter(Uint8List.fromList(key)));
  final out = Uint8List(body.length);
  var previous = Uint8List.fromList(iv);
  final block = Uint8List(16);
  for (var offset = 0; offset < body.length; offset += 16) {
    engine.processBlock(body, offset, block, 0);
    for (var i = 0; i < 16; i++) {
      out[offset + i] = block[i] ^ previous[i];
    }
    previous = body.sublist(offset, offset + 16);
  }
  return _removePadding(out);
}

Uint8List _aesEncrypt(List<int> key, Uint8List data) {
  final padded = _addPadding(data);
  final iv = Uint8List(16);
  final engine = AESEngine()..init(true, KeyParameter(Uint8List.fromList(key)));
  final out = Uint8List(16 + padded.length);
  out.setRange(0, 16, iv);
  var previous = iv;
  final block = Uint8List(16);
  for (var offset = 0; offset < padded.length; offset += 16) {
    for (var i = 0; i < 16; i++) {
      block[i] = padded[offset + i] ^ previous[i];
    }
    engine.processBlock(block, 0, out, 16 + offset);
    previous = out.sublist(16 + offset, 32 + offset);
  }
  return out;
}

Uint8List _addPadding(Uint8List data) {
  final padLength = 16 - data.length % 16;
  final padded = Uint8List(data.length + padLength)..setRange(0, data.length, data);
  for (var i = 0; i < padLength; i++) {
    padded[data.length + i] = padLength;
  }
  return padded;
}

Uint8List _removePadding(Uint8List data) {
  if (data.isEmpty) return data;
  final padLength = data[data.length - 1];
  if (padLength < 1 || padLength > 16 || padLength > data.length) return data;
  for (var i = data.length - padLength; i < data.length; i++) {
    if (data[i] != padLength) return data;
  }
  return Uint8List.sublistView(data, 0, data.length - padLength);
}

// ------------------------------------------------------------------ 密钥推导

List<int> _padPassword(String password) {
  final bytes = latin1Encode(password);
  if (bytes.length >= 32) return bytes.sublist(0, 32);
  return <int>[...bytes, ..._passwordPadding.sublist(0, 32 - bytes.length)];
}

Uint8List _rc4FileKey(String password, Map<String, Object?> encrypt, Uint8List? id0) {
  final revision = encrypt['R'] as int;
  final length = encrypt['Length'];
  final keyBits = length is int ? length : 40;
  var permission = encrypt['P'] as int;
  if (permission >= 0x80000000) permission -= 0x100000000;

  final buffer = BytesBuilder(copy: false)
    ..add(_padPassword(password))
    ..add((encrypt['O']! as Uint8List).sublist(0, 32))
    ..add(_int32(permission));
  if (id0 != null) buffer.add(id0);
  if (revision >= 4 && encrypt['EncryptMetadata'] == false) {
    buffer.add(const <int>[0xFF, 0xFF, 0xFF, 0xFF]);
  }
  var key = Uint8List.fromList(md5.convert(buffer.takeBytes()).bytes);
  final keyLength = (keyBits ~/ 8).clamp(5, 16);
  key = Uint8List.fromList(key.sublist(0, keyLength));
  if (revision >= 3) {
    for (var i = 0; i < 50; i++) {
      key = Uint8List.fromList(md5.convert(key).bytes.sublist(0, keyLength));
    }
  }
  return key;
}

List<int> _int32(int value) {
  final v = value & 0xFFFFFFFF;
  return <int>[v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF];
}

Uint8List? _checkUserPasswordRc4(String password, Map<String, Object?> encrypt, Uint8List? id0) {
  final key = _rc4FileKey(password, encrypt, id0);
  final u = encrypt['U']! as Uint8List;
  if ((encrypt['R'] as int) == 2) {
    return _bytesEqual(rc4(key, _passwordPadding), u.sublist(0, 32)) ? key : null;
  }
  var x = rc4(key, Uint8List.fromList(md5.convert(<int>[..._passwordPadding, if (id0 != null) ...id0]).bytes));
  for (var i = 1; i <= 19; i++) {
    final xorKey = Uint8List.fromList(<int>[for (final byte in key) byte ^ i]);
    x = rc4(xorKey, x);
  }
  return _bytesEqual(x.sublist(0, 16), u.sublist(0, 16)) ? key : null;
}

/// ISO 32000-2 算法 2.B：迭代哈希，用于 AES-256 的口令校验与中间密钥。
Uint8List _hash2B(List<int> password, List<int> salt, List<int> userData, int revision) {
  var k = sha256.convert(<int>[...password, ...salt, ...userData]).bytes;
  var round = 0;
  while (true) {
    final repeated = <int>[];
    for (var i = 0; i < 64; i++) {
      repeated.addAll(password);
      repeated.addAll(k);
      repeated.addAll(userData);
    }
    final encrypted = _aesCbcEncryptRaw(k, repeated);
    final selector = encrypted.take(16).fold<int>(0, (a, b) => a + b) % 3;
    k = switch (selector) {
      0 => sha256.convert(encrypted).bytes,
      1 => sha384.convert(encrypted).bytes,
      _ => sha512.convert(encrypted).bytes,
    };
    round++;
    if (round >= 64 && encrypted.last <= round - 32) break;
  }
  return Uint8List.fromList(k.sublist(0, 32));
}

/// AES-CBC 解密，无填充；IV 全 0，长度必须是 16 的倍数。
Uint8List _aesCbcDecryptRaw(List<int> key, List<int> data) {
  final engine = AESEngine()..init(false, KeyParameter(Uint8List.fromList(key.sublist(0, 32))));
  final out = Uint8List(data.length);
  var previous = Uint8List(16);
  final block = Uint8List(16);
  for (var offset = 0; offset < data.length; offset += 16) {
    engine.processBlock(Uint8List.fromList(data), offset, block, 0); // D(C)
    for (var i = 0; i < 16; i++) {
      out[offset + i] = block[i] ^ previous[i];
    }
    previous = Uint8List.fromList(data.sublist(offset, offset + 16));
  }
  return out;
}

/// AES-CBC，无填充（长度必须为 16 的倍数），IV 全 0。
Uint8List _aesCbcEncryptRaw(List<int> key, List<int> data) {
  final engine = AESEngine()..init(true, KeyParameter(Uint8List.fromList(key.sublist(0, 16))));
  final out = Uint8List(data.length);
  // ISO 32000-2 算法 2.B：IV 取密钥的第 16..31 字节
  var previous = Uint8List.fromList(key.sublist(16, 32));
  final block = Uint8List(16);
  for (var offset = 0; offset < data.length; offset += 16) {
    for (var i = 0; i < 16; i++) {
      block[i] = data[offset + i] ^ previous[i];
    }
    engine.processBlock(block, 0, out, offset);
    previous = Uint8List.fromList(out.sublist(offset, offset + 16));
  }
  return out;
}

Uint8List? _aes256FileKey(String password, Map<String, Object?> encrypt) {
  final u = encrypt['U']! as Uint8List;
  final revision = encrypt['R'] as int;
  final passwordBytes = latin1Encode(password);
  final hash = _hash2B(passwordBytes, u.sublist(32, 40), const <int>[], revision);
  if (!_bytesEqual(hash, u.sublist(0, 32))) return null;
  final intermediate = _hash2B(passwordBytes, u.sublist(40, 48), const <int>[], revision);
  final ue = encrypt['UE']! as Uint8List;
  // UE 是 32 字节密文：AES-256-CBC、IV 全 0、没有填充，不能按“16 字节 IV + 密文”处理
  return _aesCbcDecryptRaw(intermediate, ue);
}

/// 依据 `/Encrypt` 字典与首个 `/ID` 推导密钥。
PdfCrypt? buildCrypt(Map<String, Object?>? encrypt, Uint8List? id0) {
  if (encrypt == null) return null;
  final filter = encrypt['Filter'];
  if (filter is PdfName && filter.value != 'Standard') {
    throw PdfFormatException('不支持的安全处理器：${filter.value}');
  }
  final v = encrypt['V'] is int ? encrypt['V']! as int : 1;
  final r = encrypt['R'] is int ? encrypt['R']! as int : 2;
  if (v != 1 && v != 2 && v != 4 && v != 5) {
    throw PdfFormatException('不支持的加密版本 V=$v');
  }
  if (encrypt['EncryptMetadata'] == false) {
    throw PdfFormatException('不支持加密的元数据（EncryptMetadata=false）');
  }

  if (v == 5) {
    final key = _aes256FileKey('', encrypt);
    if (key == null) throw PdfPasswordRequiredException('PDF 设置了打开密码，无法写入书签');
    return PdfCrypt(fileKey: key, version: 5, revision: r, method: 'AESV3');
  }

  final key = _checkUserPasswordRc4('', encrypt, id0);
  if (key == null) throw PdfPasswordRequiredException('PDF 设置了打开密码，无法写入书签');

  var method = 'RC4';
  if (v == 4) {
    final cryptFilters = encrypt['CF'];
    final map = cryptFilters is Map ? cryptFilters : const <String, Object?>{};
    String methodOf(Object? streamName) {
      if (streamName is! PdfName || streamName.value == 'Identity') return 'Identity';
      final entry = map[streamName.value];
      final cfm = entry is Map ? entry['CFM'] : null;
      return cfm is PdfName ? cfm.value : 'Identity';
    }

    final streamMethod = methodOf(encrypt['StmF']);
    final stringMethod = methodOf(encrypt['StrF']);
    if (streamMethod != stringMethod) {
      throw PdfFormatException('字符串与流使用不同的加密算法，暂不支持');
    }
    if (streamMethod != 'RC4' && streamMethod != 'AESV2' && streamMethod != 'Identity') {
      throw PdfFormatException('不支持的加密算法：$streamMethod');
    }
    method = streamMethod;
  }
  return PdfCrypt(fileKey: key, version: v, revision: r, method: method);
}

bool _bytesEqual(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Latin-1 编码，口令与名称都用它保持字节一一对应。
Uint8List latin1Encode(String text) {
  final bytes = Uint8List(text.length);
  for (var i = 0; i < text.length; i++) {
    bytes[i] = text.codeUnitAt(i) & 0xFF;
  }
  return bytes;
}
