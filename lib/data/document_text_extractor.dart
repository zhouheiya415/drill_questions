import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:pdf_document/pdf_document.dart';
import 'package:pdf_graphics/pdf_graphics.dart';
import 'package:xml/xml.dart';

class ExtractedDocument {
  const ExtractedDocument({
    required this.fileName,
    required this.kind,
    required this.text,
    this.pageCount,
    this.truncated = false,
  });

  final String fileName;
  final String kind;
  final String text;
  final int? pageCount;
  final bool truncated;

  int get characterCount => text.length;
}

class DocumentExtractionException implements Exception {
  DocumentExtractionException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Extracts readable text from user-provided study material.
///
/// Supported containers are PDF, DOCX, UTF-8 text and Markdown. Scanned PDFs
/// without a text layer are explicitly reported rather than silently treated
/// as empty.
class DocumentTextExtractor {
  const DocumentTextExtractor();

  static const int maxBytes = 40 * 1024 * 1024;
  static const int maxCharacters = 220000;
  static const int maxPdfPages = 300;

  Future<ExtractedDocument> extract({
    required String fileName,
    required Uint8List bytes,
  }) async {
    if (bytes.isEmpty) {
      throw DocumentExtractionException('文件为空。');
    }
    if (bytes.length > maxBytes) {
      throw DocumentExtractionException('文件超过 40 MB，请先拆分后再导入。');
    }
    final lower = fileName.toLowerCase();
    if (lower.endsWith('.pdf')) {
      final result = await Isolate.run(() => _extractPdf(fileName, bytes));
      return result;
    }
    if (lower.endsWith('.docx')) {
      return _extractDocx(fileName, bytes);
    }
    if (lower.endsWith('.txt') ||
        lower.endsWith('.md') ||
        lower.endsWith('.markdown')) {
      return _extractPlainText(fileName, bytes, lower);
    }
    if (lower.endsWith('.doc')) {
      throw DocumentExtractionException(
        '暂不支持旧版 .doc，请用 Word 另存为 .docx 或 PDF 后再上传。',
      );
    }
    throw DocumentExtractionException('不支持的文件类型；资料文件支持 PDF、DOCX、TXT、Markdown。');
  }

  static ExtractedDocument _extractPdf(String fileName, Uint8List bytes) {
    late final PdfDocument document;
    try {
      document = PdfDocument.open(bytes);
    } catch (error) {
      throw DocumentExtractionException('PDF 打开失败，文件可能已加密或损坏：$error');
    }

    final totalPages = document.pageCount;
    final pageLimit = totalPages > maxPdfPages ? maxPdfPages : totalPages;
    final buffer = StringBuffer();
    var extractedAny = false;
    var truncated = totalPages > pageLimit;
    for (var i = 0; i < pageLimit; i++) {
      String pageText = '';
      try {
        pageText = PdfTextExtractor.extract(document, i).text.trim();
      } catch (_) {
        // Continue with other pages; some malformed pages can fail while the
        // rest of the document remains readable.
      }
      if (pageText.isEmpty) continue;
      extractedAny = true;
      if (buffer.length + pageText.length + 2 > maxCharacters) {
        final remaining = maxCharacters - buffer.length;
        if (remaining > 0) {
          buffer.writeln(pageText.substring(0, remaining));
        }
        truncated = true;
        break;
      }
      buffer
        ..writeln(pageText)
        ..writeln();
    }

    final text = _normalize(buffer.toString());
    if (!extractedAny || text.trim().isEmpty) {
      throw DocumentExtractionException(
        '这个 PDF 没有可提取的文字层，可能是扫描图片版。'
        '请先使用 OCR 转成可复制文本，或上传 Word/TXT 版本。',
      );
    }
    return ExtractedDocument(
      fileName: fileName,
      kind: 'PDF',
      text: text,
      pageCount: totalPages,
      truncated: truncated,
    );
  }

  static ExtractedDocument _extractDocx(String fileName, Uint8List bytes) {
    late final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes, verify: false);
    } catch (error) {
      throw DocumentExtractionException('DOCX 文件损坏或格式不正确：$error');
    }
    ArchiveFile? documentFile;
    for (final file in archive.files) {
      if (file.name == 'word/document.xml') {
        documentFile = file;
        break;
      }
    }
    if (documentFile == null) {
      throw DocumentExtractionException('DOCX 中找不到正文内容。');
    }
    late final XmlDocument xml;
    try {
      xml = XmlDocument.parse(utf8.decode(documentFile.content));
    } catch (error) {
      throw DocumentExtractionException('Word 正文解析失败：$error');
    }
    final body = xml.descendants.whereType<XmlElement>().firstWhere(
      (element) => element.name.local == 'body',
      orElse: () => xml.rootElement,
    );
    final buffer = StringBuffer();
    void visit(XmlNode node) {
      if (node is! XmlElement) return;
      final local = node.name.local;
      if (local == 't') {
        buffer.write(node.innerText);
        return;
      }
      if (local == 'tab') {
        buffer.write('\t');
        return;
      }
      if (local == 'br' || local == 'cr') {
        buffer.write('\n');
        return;
      }
      for (final child in node.children) {
        visit(child);
      }
      if (local == 'p' || local == 'tr') {
        buffer.write('\n');
      }
    }

    for (final child in body.children) {
      visit(child);
    }
    var text = _normalize(buffer.toString());
    var truncated = false;
    if (text.length > maxCharacters) {
      text = text.substring(0, maxCharacters);
      truncated = true;
    }
    if (text.trim().isEmpty) {
      throw DocumentExtractionException('Word 文档中没有可读取的文字。');
    }
    return ExtractedDocument(
      fileName: fileName,
      kind: 'DOCX',
      text: text,
      truncated: truncated,
    );
  }

  static ExtractedDocument _extractPlainText(
    String fileName,
    Uint8List bytes,
    String lower,
  ) {
    String text;
    try {
      text = utf8.decode(bytes, allowMalformed: false);
    } catch (_) {
      throw DocumentExtractionException('文本文件不是 UTF-8 编码，请另存为 UTF-8 后再上传。');
    }
    if (text.startsWith('\uFEFF')) text = text.substring(1);
    text = _normalize(text);
    var truncated = false;
    if (text.length > maxCharacters) {
      text = text.substring(0, maxCharacters);
      truncated = true;
    }
    if (text.trim().isEmpty) {
      throw DocumentExtractionException('文本文件中没有内容。');
    }
    return ExtractedDocument(
      fileName: fileName,
      kind: lower.endsWith('.txt') ? 'TXT' : 'Markdown',
      text: text,
      truncated: truncated,
    );
  }

  static String _normalize(String value) {
    return value
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll(RegExp(r'[ \t]+\n'), '\n')
        .replaceAll(RegExp(r'\n{4,}'), '\n\n\n')
        .trim();
  }
}
