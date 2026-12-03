import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liti/data/xlsx_codec.dart';

void main() {
  test('reads shared strings and inline strings from an XLSX sheet', () {
    final archive = Archive();
    archive.add(
      ArchiveFile.string(
        '[Content_Types].xml',
        '<?xml version="1.0"?>'
            '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
            '<Default Extension="xml" ContentType="application/xml"/>'
            '</Types>',
      ),
    );
    archive.add(
      ArchiveFile.string(
        'xl/sharedStrings.xml',
        '<?xml version="1.0"?>'
            '<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
            '<si><t>模块</t></si>'
            '<si><r><t>言</t></r><r><t>语</t></r></si>'
            '</sst>',
      ),
    );
    archive.add(
      ArchiveFile.string(
        'xl/worksheets/sheet1.xml',
        '<?xml version="1.0"?>'
            '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
            '<sheetData>'
            '<row r="1">'
            '<c r="A1" t="s"><v>0</v></c>'
            '<c r="B1" t="s"><v>1</v></c>'
            '<c r="C1" t="inlineStr"><is><t>题干</t></is></c>'
            '</row>'
            '</sheetData>'
            '</worksheet>',
      ),
    );
    final bytes = ZipEncoder().encodeBytes(archive);
    final sheets = XlsxCodec.decode(bytes);
    expect(sheets.length, 1);
    expect(sheets.single.rows.single, ['模块', '言语', '题干']);
  });
}
