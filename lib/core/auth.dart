/// 官网 UC SDK 的 X-ND-AUTH 生成与登录凭据解析。
///
/// 签名原文为四行（末尾必须有空行，每段以 \n 分隔）：
///   {nonce}\n{METHOD}\n{解码后的 path}{?query}\n{hostname}\n
///
/// 中文文件名必须先 unquote 再签名；hostname 不含端口；不签 fragment。
library;

import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// 官网 Ze() 的字符表，下标取 ceil(35 * random)，因此 0 几乎抽不到。
const String _nonceAlphabet = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ';

final Random _random = Random.secure();

/// 登录凭据；[macKey] 为空时只能生成占位头。
class TokenCredentials {
  const TokenCredentials({this.accessToken = '', this.macKey, this.diff = 0});

  final String accessToken;
  final String? macKey;
  final int diff;

  bool get isEmpty => accessToken.isEmpty;
}

/// 粘贴内容不是含 access_token、mac_key、diff 的 JSON。
class TokenInputError implements Exception {
  TokenInputError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 按官网 Fe(diff) 生成 nonce：用服务器时间近似值，避免本地时钟偏差导致签名被拒。
String generateNonce({int diff = 0, Random? random}) {
  final source = random ?? _random;
  final suffix = StringBuffer();
  for (var i = 0; i < 8; i++) {
    suffix.write(_nonceAlphabet[(35 * source.nextDouble()).ceil().clamp(0, 35)]);
  }
  final stamp = DateTime.now().millisecondsSinceEpoch + diff;
  return '$stamp:$suffix';
}

/// 构造官网 ze() 的 HMAC 原文。path 先解码，query 原样保留，host 不含端口。
String signatureString(Uri url, String method, String nonce) {
  final path = Uri.decodeFull(url.path);
  final query = url.hasQuery ? '?${url.query}' : '';
  return '$nonce\n${method.toUpperCase()}\n$path$query\n${url.host}\n';
}

/// HMAC-SHA256(mac_key, 原文) 的 Base64，对应官网 CryptoJS.HmacSHA256(...).toString(Base64)。
String signMac(String text, String macKey) {
  final digest = Hmac(sha256, utf8.encode(macKey)).convert(utf8.encode(text));
  return base64.encode(digest.bytes);
}

/// 生成当前 URL 的 X-ND-AUTH；[nonce] 仅供测试注入。
String buildNdAuth({
  required Uri url,
  String method = 'GET',
  TokenCredentials credentials = const TokenCredentials(),
  String? nonce,
}) {
  final tokenId = credentials.accessToken.isEmpty ? '0' : credentials.accessToken;
  final macKey = credentials.macKey;
  if (macKey == null || macKey.isEmpty) {
    // 旧版匿名 / 仅 Token 格式。CDN 有时只看 id，较严的对象存储会因此 400。
    return 'MAC id="$tokenId",nonce="0",mac="0"';
  }
  final value = nonce ?? generateNonce(diff: credentials.diff);
  final mac = signMac(signatureString(url, method, value), macKey);
  return 'MAC id="$tokenId",nonce="$value",mac="$mac"';
}

/// 把已保存的字段格式化成设置窗口使用的三项 JSON。
String formatTokenJson(TokenCredentials credentials) {
  return const JsonEncoder.withIndent('  ').convert(<String, Object?>{
    'access_token': credentials.accessToken,
    'mac_key': credentials.macKey ?? '',
    'diff': credentials.diff,
  });
}

const List<String> _requiredFields = <String>['access_token', 'mac_key', 'diff'];

/// 解析设置窗口的粘贴内容；空内容表示清除凭据。
TokenCredentials parseTokenInput(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return const TokenCredentials();

  Object? data;
  try {
    data = jsonDecode(text);
  } on FormatException {
    throw TokenInputError('登录凭据必须是 JSON，且包含 access_token、mac_key、diff 三项。');
  }
  // 从控制台复制 JSON.stringify 结果时，有时会带上一层引号。
  if (data is String) {
    try {
      data = jsonDecode(data);
    } on FormatException {
      throw TokenInputError('登录凭据必须是 JSON，且包含 access_token、mac_key、diff 三项。');
    }
  }
  if (data is! Map<String, dynamic>) {
    throw TokenInputError('登录凭据必须是包含 access_token、mac_key、diff 的 JSON 对象。');
  }

  final map = data as Map<String, dynamic>;
  final missing = _requiredFields.where((field) => !map.containsKey(field)).toList();
  if (missing.isNotEmpty) {
    throw TokenInputError('登录凭据缺少字段：${missing.join('、')}。必须包含 access_token、mac_key、diff 三项。');
  }

  final token = data['access_token'];
  final macKey = data['mac_key'];
  if (token is! String || token.trim().isEmpty) {
    throw TokenInputError('access_token 必须是非空字符串。');
  }
  if (macKey is! String || macKey.trim().isEmpty) {
    throw TokenInputError('mac_key 必须是非空字符串。');
  }

  final diffValue = data['diff'];
  int diff;
  if (diffValue is int) {
    diff = diffValue;
  } else if (diffValue is String) {
    diff = int.tryParse(diffValue) ?? (throw TokenInputError('diff 必须是整数。'));
  } else if (diffValue is num) {
    diff = diffValue.toInt();
  } else {
    throw TokenInputError('diff 必须是整数。');
  }

  return TokenCredentials(accessToken: token.trim(), macKey: macKey, diff: diff);
}
