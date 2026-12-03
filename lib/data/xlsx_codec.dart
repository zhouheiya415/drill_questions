import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

class XlsxSheetData {
  const XlsxSheetData({required this.name, required this.rows});

  final String name;
  final List<List<String>> rows;
}

/// Small, deliberately focused XLSX reader/writer.
///
/// It supports the structures used by the import template and most ordinary
/// question-bank workbooks: shared strings, inline strings, cached formula
/// values and multiple worksheets. Styling, dates and merged-cell expansion
/// are not needed for the import flow and are intentionally ignored.
class XlsxCodec {
  const XlsxCodec._();

  static List<XlsxSheetData> decode(Uint8List bytes) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes, verify: false);
    } catch (error) {
      throw FormatException('不是有效的 XLSX 文件：$error');
    }

    final sharedStrings = _readSharedStrings(archive);
    final sheetFiles = archive.files
        .where(
          (file) =>
              file.isFile &&
              RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(file.name),
        )
        .toList();
    sheetFiles.sort((a, b) {
      final ai = _sheetNumber(a.name);
      final bi = _sheetNumber(b.name);
      return ai.compareTo(bi);
    });
    if (sheetFiles.isEmpty) {
      throw const FormatException('XLSX 中没有工作表。');
    }

    final sheets = <XlsxSheetData>[];
    for (var index = 0; index < sheetFiles.length; index++) {
      final file = sheetFiles[index];
      try {
        final xml = XmlDocument.parse(utf8.decode(file.content));
        final rows = _readSheet(xml, sharedStrings);
        sheets.add(XlsxSheetData(name: '工作表 ${index + 1}', rows: rows));
      } catch (_) {
        // Try the next sheet; a malformed chart sheet should not hide a valid
        // worksheet later in the archive.
      }
    }
    final nonEmpty = sheets.where((sheet) => sheet.rows.isNotEmpty).toList();
    if (nonEmpty.isEmpty) {
      throw const FormatException('XLSX 中没有可用数据。');
    }
    return nonEmpty;
  }

  static Uint8List build({
    required String sheetName,
    required List<List<String>> rows,
  }) {
    final archive = Archive();
    archive.add(
      ArchiveFile.string(
        '[Content_Types].xml',
        '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
  <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
  <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
</Types>''',
      ),
    );
    archive.add(
      ArchiveFile.string(
        '_rels/.rels',
        '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
</Relationships>''',
      ),
    );
    archive.add(
      ArchiveFile.string(
        'xl/workbook.xml',
        '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <sheets><sheet name="${_escapeXml(sheetName)}" sheetId="1" r:id="rId1"/></sheets>
</workbook>''',
      ),
    );
    archive.add(
      ArchiveFile.string(
        'xl/_rels/workbook.xml.rels',
        '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
  <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
</Relationships>''',
      ),
    );
    archive.add(
      ArchiveFile.string(
        'xl/styles.xml',
        '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <fonts count="1"><font><sz val="11"/><name val="Microsoft YaHei"/></font></fonts>
  <fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>
  <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
  <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
  <cellXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/></cellXfs>
</styleSheet>''',
      ),
    );
    archive.add(
      ArchiveFile.string('xl/worksheets/sheet1.xml', _sheetXml(rows)),
    );
    return ZipEncoder().encodeBytes(archive);
  }

  static List<String> _readSharedStrings(Archive archive) {
    ArchiveFile? file;
    for (final entry in archive.files) {
      if (entry.name == 'xl/sharedStrings.xml') {
        file = entry;
        break;
      }
    }
    if (file == null) return const [];
    try {
      final document = XmlDocument.parse(utf8.decode(file.content));
      return [
        for (final item in document.descendants.whereType<XmlElement>())
          if (item.name.local == 'si') _textOf(item),
      ];
    } catch (_) {
      return const [];
    }
  }

  static List<List<String>> _readSheet(
    XmlDocument document,
    List<String> sharedStrings,
  ) {
    final rowsByIndex = <int, List<String>>{};
    var fallbackRow = 0;
    for (final row in document.descendants.whereType<XmlElement>()) {
      if (row.name.local != 'row') continue;
      final rowIndex =
          int.tryParse(row.getAttribute('r') ?? '') ?? (fallbackRow + 1);
      fallbackRow = rowIndex;
      final values = <int, String>{};
      var fallbackColumn = 0;
      for (final cell in row.descendants.whereType<XmlElement>()) {
        if (cell.name.local != 'c') continue;
        final ref = cell.getAttribute('r');
        final column = ref == null ? fallbackColumn : _columnIndex(ref);
        fallbackColumn = column + 1;
        final type = cell.getAttribute('t');
        String value;
        if (type == 'inlineStr') {
          final inline = cell.descendants.whereType<XmlElement>().where(
            (element) => element.name.local == 'is',
          );
          value = inline.isEmpty ? '' : _textOf(inline.first);
        } else {
          final raw = cell.descendants.whereType<XmlElement>().where(
            (element) => element.name.local == 'v',
          );
          final rawValue = raw.isEmpty ? '' : raw.first.innerText;
          if (type == 's') {
            final index = int.tryParse(rawValue);
            value = index != null && index >= 0 && index < sharedStrings.length
                ? sharedStrings[index]
                : '';
          } else if (type == 'b') {
            value = rawValue == '1' ? 'TRUE' : 'FALSE';
          } else {
            value = rawValue;
          }
        }
        if (value.isNotEmpty) values[column] = value;
      }
      if (values.isEmpty) continue;
      final maxColumn = values.keys.reduce((a, b) => a > b ? a : b);
      rowsByIndex[rowIndex] = [
        for (var i = 0; i <= maxColumn; i++) values[i] ?? '',
      ];
    }
    final indexes = rowsByIndex.keys.toList()..sort();
    return [for (final index in indexes) rowsByIndex[index]!];
  }

  static String _sheetXml(List<List<String>> rows) {
    final buffer = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..writeln(
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">',
      )
      ..writeln('<sheetData>');
    for (var rowIndex = 0; rowIndex < rows.length; rowIndex++) {
      final row = rows[rowIndex];
      buffer.writeln('<row r="${rowIndex + 1}">');
      for (var column = 0; column < row.length; column++) {
        final value = row[column];
        if (value.isEmpty) continue;
        final ref = '${_columnName(column)}${rowIndex + 1}';
        buffer.writeln(
          '<c r="$ref" t="inlineStr"><is><t xml:space="preserve">'
          '${_escapeXml(value)}</t></is></c>',
        );
      }
      buffer.writeln('</row>');
    }
    buffer
      ..writeln('</sheetData>')
      ..writeln('</worksheet>');
    return buffer.toString();
  }

  static String _textOf(XmlElement element) {
    final buffer = StringBuffer();
    void visit(XmlNode node) {
      if (node is XmlText) {
        buffer.write(node.value);
        return;
      }
      if (node is XmlElement) {
        if (node.name.local == 'tab') buffer.write('\t');
        if (node.name.local == 'br') buffer.write('\n');
        for (final child in node.children) {
          visit(child);
        }
      }
    }

    for (final child in element.children) {
      visit(child);
    }
    return buffer.toString();
  }

  static int _columnIndex(String reference) {
    var value = 0;
    for (final code in reference.toUpperCase().codeUnits) {
      if (code < 65 || code > 90) break;
      value = value * 26 + (code - 64);
    }
    return value - 1;
  }

  static String _columnName(int index) {
    var value = index + 1;
    final buffer = StringBuffer();
    while (value > 0) {
      final rest = (value - 1) % 26;
      buffer.writeCharCode(65 + rest);
      value = (value - 1) ~/ 26;
    }
    return buffer.toString().split('').reversed.join();
  }

  static int _sheetNumber(String name) {
    final match = RegExp(r'sheet(\d+)\.xml$').firstMatch(name);
    return int.tryParse(match?.group(1) ?? '') ?? 0;
  }

  static String _escapeXml(String value) {
    return value
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }
}
