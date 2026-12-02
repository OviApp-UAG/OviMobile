import 'dart:convert';
import 'dart:typed_data';

import 'export_models.dart';

/// Minimal OOXML writer. Uses inline strings and a ZIP store container, so no
/// external package or formula evaluation is needed.
class XlsxWriter {
  List<int> write(ExportDataset dataset) {
    final rows = <List<String>>[
      ['seccion', 'registro_json'],
      for (final row in dataset.rows) [row.section, jsonEncode(row.fields)],
    ];
    final manifest = <List<String>>[
      ['clave', 'valor'],
      ['version_plantilla', exportTemplateVersion],
      ['contrato', exportContractId],
      ['version_contrato', exportContractVersion],
      ['ranch_id', dataset.ranchId],
      ['rancho', dataset.ranchName],
      ['fecha_corte', dataset.cutAt.toUtc().toIso8601String()],
      ['condicion_copia', dataset.offline ? staleCopyLabel : 'En línea'],
    ];
    return _zip({
      '[Content_Types].xml': _contentTypes,
      '_rels/.rels': _rootRels,
      'xl/workbook.xml': _workbook,
      'xl/_rels/workbook.xml.rels': _workbookRels,
      'xl/worksheets/sheet1.xml': _sheet(rows),
      'xl/worksheets/sheet2.xml': _sheet(manifest),
    });
  }

  static const _contentTypes =
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
      '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
      '<Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
      '</Types>';
  static const _rootRels =
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>';
  static const _workbook =
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<sheets><sheet name="Datos" sheetId="1" r:id="rId1"/><sheet name="Metadatos" sheetId="2" r:id="rId2"/></sheets></workbook>';
  static const _workbookRels =
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet2.xml"/></Relationships>';

  static String _sheet(List<List<String>> rows) {
    String col(int n) {
      var result = '';
      while (n > 0) {
        n--;
        result = String.fromCharCode(65 + n % 26) + result;
        n ~/= 26;
      }
      return result;
    }

    final out = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8"?>'
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>',
    );
    for (var r = 0; r < rows.length; r++) {
      out.write('<row r="${r + 1}">');
      for (var c = 0; c < rows[r].length; c++) {
        out.write(
          '<c r="${col(c + 1)}${r + 1}" t="inlineStr"><is><t xml:space="preserve">${_xml(rows[r][c])}</t></is></c>',
        );
      }
      out.write('</row>');
    }
    return '${out.toString()}</sheetData></worksheet>';
  }

  static String _xml(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  static List<int> _zip(Map<String, String> files) {
    final out = BytesBuilder(copy: false);
    final central = BytesBuilder(copy: false);
    var offset = 0;
    for (final entry in files.entries) {
      final name = utf8.encode(entry.key);
      final data = utf8.encode(entry.value);
      final crc = _crc32(data);
      final local = BytesBuilder(copy: false)
        ..add(_u32(0x04034b50))
        ..add(_u16(20))
        ..add(_u16(0x0800))
        ..add(_u16(0))
        ..add(_u16(0))
        ..add(_u16(0))
        ..add(_u32(crc))
        ..add(_u32(data.length))
        ..add(_u32(data.length))
        ..add(_u16(name.length))
        ..add(_u16(0))
        ..add(name)
        ..add(data);
      final bytes = local.takeBytes();
      out.add(bytes);
      central.add(_u32(0x02014b50));
      central.add(_u16(20));
      central.add(_u16(20));
      central.add(_u16(0x0800));
      central.add(_u16(0));
      central.add(_u16(0));
      central.add(_u16(0));
      central.add(_u32(crc));
      central.add(_u32(data.length));
      central.add(_u32(data.length));
      central.add(_u16(name.length));
      central.add(_u16(0));
      central.add(_u16(0));
      central.add(_u16(0));
      central.add(_u16(0));
      central.add(_u32(0));
      central.add(_u32(offset));
      central.add(name);
      offset += bytes.length;
    }
    final directory = central.takeBytes();
    out.add(directory);
    out.add(_u32(0x06054b50));
    out.add(_u16(0));
    out.add(_u16(0));
    out.add(_u16(files.length));
    out.add(_u16(files.length));
    out.add(_u32(directory.length));
    out.add(_u32(offset));
    out.add(_u16(0));
    return out.takeBytes();
  }

  static List<int> _u16(int v) => [v & 255, (v >> 8) & 255];
  static List<int> _u32(int v) => [
    v & 255,
    (v >> 8) & 255,
    (v >> 16) & 255,
    (v >> 24) & 255,
  ];
  static int _crc32(List<int> data) {
    var crc = 0xffffffff;
    for (final byte in data) {
      crc ^= byte;
      for (var i = 0; i < 8; i++) {
        crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
      }
    }
    return (crc ^ 0xffffffff) & 0xffffffff;
  }
}
