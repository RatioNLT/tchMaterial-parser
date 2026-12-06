import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tchmaterial_parser/core/pdf/pdf_document.dart';
import 'package:tchmaterial_parser/core/pdf/pdf_parser.dart';
import 'package:tchmaterial_parser/core/pdf/pdf_types.dart';

/// 临时诊断：把各样本的加密参数打印出来，便于定位密钥推导问题。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final name in <String>['plain.pdf', 'objstm.pdf', 'aes128.pdf', 'aes256.pdf', 'rc4.pdf']) {
    test('diagnose $name', () {
      final bytes = File('test/fixtures/$name').readAsBytesSync();
      final encryptIndex = _find(bytes, '/Encrypt');
      String encryptDict = '<none>';
      if (encryptIndex >= 0) {
        final lexer = PdfLexer(bytes, encryptIndex + 8);
        final ref = lexer.readObject();
        if (ref is PdfRef) {
          final document = PdfDocumentData(bytes);
          final dict = document.readDictionary(ref.number);
          encryptDict = '${dict?.keys.toList()} '
              'V=${dict?['V']} R=${dict?['R']} Length=${dict?['Length']} '
              'O=${(dict?['O'] as Uint8List?)?.length} U=${(dict?['U'] as Uint8List?)?.length} '
              'UE=${(dict?['UE'] as Uint8List?)?.length} CF=${dict?['CF']} StmF=${dict?['StmF']}';
        } else {
          encryptDict = 'ref=$ref';
        }
      }
      String objectStreams = '';
      try {
        final document = PdfDocumentData(bytes);
        for (final number in document.slices.keys) {
          final value = document.readObject(number);
          if (value is PdfStream) {
            final type = value.dictionary['Type'];
            objectStreams += '\n  #$number type=$type len=${value.raw.length} '
                'len%16=${value.raw.length % 16} filter=${value.dictionary['Filter']}';
          }
        }
      } on Exception catch (error) {
        objectStreams = '\n  ERROR: $error';
      }
      // ignore: avoid_print
      print('DIAG $name encrypt=$encryptDict$objectStreams');
      expect(true, isTrue);
    });
  }
}

int _find(Uint8List bytes, String pattern) {
  for (var i = 0; i + pattern.length <= bytes.length; i++) {
    var matched = true;
    for (var k = 0; k < pattern.length; k++) {
      if (bytes[i + k] != pattern.codeUnitAt(k)) {
        matched = false;
        break;
      }
    }
    if (matched) return i;
  }
  return -1;
}
