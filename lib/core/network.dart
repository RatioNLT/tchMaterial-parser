/// 全局 HTTP 客户端：统一请求头、超时、按 URL 现算的 X-ND-AUTH 与敏感信息脱敏。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'auth.dart';

/// 连接超时与相邻两次收数据的超时；缺少超时会让卡住的请求永久挂起。
const Duration kConnectTimeout = Duration(seconds: 10);
const Duration kReceiveTimeout = Duration(seconds: 60);

/// 公开 JSON 接口的固定请求头；X-ND-AUTH 只是占位，私有资源一律走 [NetworkClient.signHeaders]。
const Map<String, String> kBaseHeaders = <String, String>{
  'Authorization': 'Bearer 0',
  'Origin': 'https://basic.smartedu.cn',
  'Referer': 'https://basic.smartedu.cn/',
  'User-Agent':
      'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/150.0.0.0 Safari/537.36',
  'X-ND-AUTH': 'MAC id="0",nonce="0",mac="0"',
};

class NetworkException implements Exception {
  NetworkException(this.message);

  final String message;

  @override
  String toString() => message;
}

class NetworkClient {
  NetworkClient({TokenCredentials Function()? credentials})
      : _credentials = credentials ?? (() => const TokenCredentials()) {
    _client.connectionTimeout = kConnectTimeout;
    // 不读取系统 / 环境变量中的代理配置，与原工具 trust_env = False 保持一致。
    _client.findProxy = (Uri uri) => 'DIRECT';
    _client.userAgent = kBaseHeaders['User-Agent'];
  }

  final TokenCredentials Function() _credentials;
  final HttpClient _client = HttpClient();

  /// 按 URL 现算签名头，用于私有 CDN 等逐请求鉴权的地址。
  Map<String, String> signHeaders(Uri url, {String method = 'GET'}) {
    final credentials = _credentials();
    return <String, String>{
      ...kBaseHeaders,
      'Authorization': 'Bearer ${credentials.accessToken.isEmpty ? '0' : credentials.accessToken}',
      'X-ND-AUTH': buildNdAuth(url: url, method: method, credentials: credentials),
    };
  }

  Future<HttpClientResponse> open(
    Uri url, {
    bool sign = false,
    int? rangeStart,
  }) async {
    final request = await _client.getUrl(url).timeout(kConnectTimeout);
    final headers = sign ? signHeaders(url) : kBaseHeaders;
    headers.forEach(request.headers.set);
    if (rangeStart != null) {
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=$rangeStart-');
    }
    try {
      return await request.close().timeout(kReceiveTimeout);
    } on TimeoutException {
      throw NetworkException('连接超时：${url.host}');
    } on SocketException catch (error) {
      throw NetworkException('网络错误：${error.message}');
    }
  }

  Future<List<int>> fetchBytes(Uri url, {bool sign = false}) async {
    final response = await open(url, sign: sign);
    if (response.statusCode >= 400) {
      await response.drain<void>();
      throw NetworkException('服务器返回 HTTP 状态码 ${response.statusCode}');
    }
    final bytes = <int>[];
    await response.timeout(kReceiveTimeout).forEach(bytes.addAll);
    return bytes;
  }

  Future<String> fetchString(Uri url, {bool sign = false}) async {
    final bytes = await fetchBytes(url, sign: sign);
    return utf8.decode(bytes, allowMalformed: true);
  }

  Future<Object?> fetchJson(Uri url, {bool sign = false}) async {
    final text = await fetchString(url, sign: sign);
    try {
      return jsonDecode(text);
    } on FormatException {
      throw NetworkException('返回内容不是合法 JSON：${url.pathSegments.isEmpty ? url : url.pathSegments.last}');
    }
  }

  /// 隐藏查询串里可能残留的 accessToken 与已保存的凭据。
  String redact(String text) {
    var result = text.replaceAllMapped(
      RegExp(r'([?&]accessToken=)[^&\s' "'" r'"]+', caseSensitive: false),
      (match) => '${match.group(1)}<已隐藏>',
    );
    final credentials = _credentials();
    for (final secret in <String?>[credentials.accessToken, credentials.macKey]) {
      if (secret != null && secret.isNotEmpty) {
        result = result.replaceAll(secret, '<已隐藏>');
      }
    }
    return result;
  }

  void close() => _client.close(force: true);
}
