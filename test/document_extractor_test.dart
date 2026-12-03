import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liti/data/document_text_extractor.dart';

void main() {
  final extractor = const DocumentTextExtractor();

  test('extracts UTF-8 text and strips BOM', () async {
    final result = await extractor.extract(
      fileName: 'questions.txt',
      bytes: Uint8List.fromList(utf8.encode('\uFEFF第一题\n选项A')),
    );
    expect(result.kind, 'TXT');
    expect(result.text, '第一题\n选项A');
  });

  test('extracts paragraphs from DOCX', () async {
    final archive = Archive();
    archive.add(
      ArchiveFile.string(
        '[Content_Types].xml',
        '<?xml version="1.0"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"/>',
      ),
    );
    archive.add(
      ArchiveFile.string(
        'word/document.xml',
        '<?xml version="1.0" encoding="UTF-8"?>'
            '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
            '<w:body>'
            '<w:p><w:r><w:t>第一段题干</w:t></w:r></w:p>'
            '<w:p><w:r><w:t>第二段材料</w:t></w:r><w:r><w:tab/><w:t>A．选项</w:t></w:r></w:p>'
            '</w:body></w:document>',
      ),
    );
    final bytes = ZipEncoder().encodeBytes(archive);
    final result = await extractor.extract(
      fileName: 'paper.docx',
      bytes: bytes,
    );
    expect(result.kind, 'DOCX');
    expect(result.text, contains('第一段题干'));
    expect(result.text, contains('第二段材料'));
    expect(result.text, contains('\tA．选项'));
  });

  test('extracts text from a PDF with a text layer', () async {
    final bytes = await File('test/fixtures/sample.pdf').readAsBytes();
    final result = await extractor.extract(
      fileName: 'sample.pdf',
      bytes: bytes,
    );
    expect(result.kind, 'PDF');
    expect(result.pageCount, 1);
    expect(result.text, contains('Sample PDF question text'));
  });

  test('rejects unsupported legacy DOC with an actionable message', () async {
    expect(
      () => extractor.extract(
        fileName: 'paper.doc',
        bytes: Uint8List.fromList([1, 2, 3]),
      ),
      throwsA(isA<DocumentExtractionException>()),
    );
  });
}
