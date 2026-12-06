import 'package:flutter_test/flutter_test.dart';
import 'package:tchmaterial_parser/core/auth.dart';

void main() {
  group('nonce', () {
    test('格式为 时间戳:8位后缀', () {
      final nonce = generateNonce();
      final parts = nonce.split(':');
      expect(parts, hasLength(2));
      expect(int.tryParse(parts[0]), isNotNull);
      expect(parts[1], hasLength(8));
      expect(RegExp(r'^[0-9A-Z]{8}$').hasMatch(parts[1]), isTrue);
    });

    test('diff 会加到时间戳上', () {
      final before = DateTime.now().millisecondsSinceEpoch;
      final nonce = generateNonce(diff: 60000);
      final stamp = int.parse(nonce.split(':')[0]);
      expect(stamp, greaterThanOrEqualTo(before + 59000));
    });
  });

  group('签名原文', () {
    test('path 先解码、query 原样保留、host 不含端口', () {
      final url = Uri.parse(
        'https://r1-ndr-private.ykt.cbern.com.cn:443/edu_product/'
        '%E4%B9%89%E5%8A%A1%E6%95%99%E8%82%B2%E6%95%99%E7%A7%91%E4%B9%A6.pkg/a.pdf?x=1',
      );
      final text = signatureString(url, 'get', '1700000000000:ABCDEFGH');
      expect(
        text,
        '1700000000000:ABCDEFGH\nGET\n'
        '/edu_product/义务教育教科书.pkg/a.pdf?x=1\n'
        'r1-ndr-private.ykt.cbern.com.cn\n',
      );
    });

    test('无 query 时没有多余的问号', () {
      final url = Uri.parse('https://example.com/a/b.pdf');
      expect(signatureString(url, 'GET', 'n'), 'n\nGET\n/a/b.pdf\nexample.com\n');
    });
  });

  group('X-ND-AUTH', () {
    test('没有 mac_key 时退回占位头，id 使用 Token', () {
      final header = buildNdAuth(
        url: Uri.parse('https://example.com/a.pdf'),
        credentials: const TokenCredentials(accessToken: 'abc'),
      );
      expect(header, 'MAC id="abc",nonce="0",mac="0"');
    });

    test('未登录时 id 为 0', () {
      final header = buildNdAuth(url: Uri.parse('https://example.com/a.pdf'));
      expect(header, 'MAC id="0",nonce="0",mac="0"');
    });

    test('有 mac_key 时生成真实 MAC（对照 Python 计算的期望值）', () {
      final url = Uri.parse(
        'https://r1-ndr-private.ykt.cbern.com.cn/edu_product/esp/assets/'
        '%E4%B9%89%E5%8A%A1%E6%95%99%E8%82%B2%E6%95%99%E7%A7%91%E4%B9%A6.pkg/a.pdf?x=1',
      );
      final header = buildNdAuth(
        url: url,
        nonce: '1700000000000:ABCDEFGH',
        credentials: const TokenCredentials(accessToken: 'tk', macKey: 'testmac'),
      );
      expect(
        header,
        'MAC id="tk",nonce="1700000000000:ABCDEFGH",'
        'mac="NEK4r1PpPVHcFPMj9A/cWXPRnL3ufX3zJVmjuEfZmYs="',
      );
    });
  });

  group('凭据解析', () {
    test('空内容表示清除', () {
      expect(parseTokenInput('  ').isEmpty, isTrue);
    });

    test('缺少字段时报错', () {
      expect(
        () => parseTokenInput('{"access_token":"a","mac_key":"b"}'),
        throwsA(isA<TokenInputError>()),
      );
    });

    test('被额外引号包裹的 JSON 也能解析', () {
      final credentials = parseTokenInput(
        '"{\\"access_token\\":\\"a\\",\\"mac_key\\":\\"b\\",\\"diff\\":\\"12\\"}"',
      );
      expect(credentials.accessToken, 'a');
      expect(credentials.macKey, 'b');
      expect(credentials.diff, 12);
    });

    test('diff 不是整数时报错', () {
      expect(
        () => parseTokenInput('{"access_token":"a","mac_key":"b","diff":"x"}'),
        throwsA(isA<TokenInputError>()),
      );
    });

    test('格式化后可以再次解析', () {
      const original = TokenCredentials(accessToken: 'a', macKey: 'b', diff: 5);
      final parsed = parseTokenInput(formatTokenJson(original));
      expect(parsed.accessToken, 'a');
      expect(parsed.macKey, 'b');
      expect(parsed.diff, 5);
    });
  });
}
