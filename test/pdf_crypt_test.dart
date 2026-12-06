import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tchmaterial_parser/core/pdf/pdf_crypt.dart';
import 'package:tchmaterial_parser/core/pdf/pdf_document.dart';
import 'package:tchmaterial_parser/core/pdf/pdf_types.dart';

Uint8List _fixture(String name) => File('test/fixtures/$name').readAsBytesSync();

/// 参考值由 pypdf 侧的计算得到，用于确认密钥推导与 pypdf 一致。
const Map<String, String> _expectedFileKeys = <String, String>{
  'rc4.pdf': '976d435c1f2eae37f2cf94bb7028bde9',
  'aes128.pdf': 'd6d4db3f53843987d5c5f724bf6bd444',
  'aes256.pdf': 'c7be576f63b5bb81b6f7a885228be6e519eeeb6a8d513be79de959083ea74721',
};

String _hex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('文件密钥推导', () {
    _expectedFileKeys.forEach((name, expected) {
      test('$name', () {
        final document = PdfDocumentData(_fixture(name));
        final crypt = document.crypt;
        expect(crypt, isNotNull, reason: '应识别为加密文件');
        expect(_hex(crypt!.fileKey), expected);
      });
    });
  });

  group('加密参数', () {
    test('RC4-128：V2 / R3 / RC4', () {
      final crypt = PdfDocumentData(_fixture('rc4.pdf')).crypt!;
      expect(crypt.version, 2);
      expect(crypt.revision, 3);
      expect(crypt.method, 'RC4');
    });

    test('AES-128：V4 / R4 / AESV2', () {
      final crypt = PdfDocumentData(_fixture('aes128.pdf')).crypt!;
      expect(crypt.version, 4);
      expect(crypt.revision, 4);
      expect(crypt.method, 'AESV2');
    });

    test('AES-256：V5 / R6 / AESV3', () {
      final crypt = PdfDocumentData(_fixture('aes256.pdf')).crypt!;
      expect(crypt.version, 5);
      expect(crypt.revision, 6);
      expect(crypt.method, 'AESV3');
    });

    test('有打开密码的文件被拒绝', () {
      expect(
        () => PdfDocumentData(_fixture('user_password.pdf')),
        throwsA(isA<PdfPasswordRequiredException>()),
      );
    });
  });

  group('RC4 加密可往返', () {
    test('同一对象号的加密结果可以解回原文', () {
      final crypt = PdfDocumentData(_fixture('rc4.pdf')).crypt!;
      final plain = Uint8List.fromList(List<int>.generate(40, (i) => i * 3 % 256));
      final encrypted = crypt.encrypt(plain, 42, 0);
      expect(_hex(crypt.decrypt(encrypted, 42, 0)), _hex(plain));
    });
  });
}
