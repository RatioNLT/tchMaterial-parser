import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tchmaterial_parser/core/pdf/pdf_crypt.dart';
import 'package:tchmaterial_parser/core/pdf/pdf_document.dart';
import 'package:tchmaterial_parser/core/pdf/pdf_parser.dart';
import 'package:tchmaterial_parser/core/pdf/pdf_types.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final name in <String>['aes128.pdf', 'aes256.pdf', 'rc4.pdf']) {
    test('diagnose $name', () {
      final bytes = File('test/fixtures/$name').readAsBytesSync();
      final document = PdfDocumentData(bytes);
      final encryptNumber = document.encryptObjectNumber;
      final dict = document.readDictionary(encryptNumber!);
      final id0 = _id0(bytes);
      var check = '';
      if (dict != null) {
        final o = dict['O'];
        final u = dict['U'];
        check = 'V=${dict['V']} R=${dict['R']} Len=${dict['Length']} P=${dict['P']} '
            'O=${o is Uint8List ? o.length : o} U=${u is Uint8List ? u.length : u} '
            'CF=${dict['CF']} StmF=${dict['StmF']} EncryptMetadata=${dict['EncryptMetadata']}';
      }
      // ignore: avoid_print
      print('DIAG $name crypt=${document.crypt?.method} rev=${document.crypt?.revision} '
          'keyLen=${document.crypt?.fileKey.length} id0=${id0?.length} $check');
      expect(true, isTrue);
    });
  }
}

Uint8List? _id0(Uint8List bytes) {
  for (var i = 0; i + 3 <= bytes.length; i++) {
    if (bytes[i] == 0x2F && bytes[i + 1] == 0x49 && bytes[i + 2] == 0x44) {
      final lexer = PdfLexer(bytes, i + 3);
      final value = lexer.readObject();
      if (value is List && value.isNotEmpty && value.first is Uint8List) {
        return value.first! as Uint8List;
      }
    }
  }
  return null;
}
