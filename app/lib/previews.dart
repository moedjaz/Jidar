import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';

import 'file_kinds.dart';
import 'theme.dart';

/// Offline preview formats. Everything here renders locally with bundled code —
/// no network fetch and no external service is involved.
enum PreviewKind {
  image,
  heic,
  video,
  pdf,
  text,
  markdown,
  csv,
  json,
  docx,
  xlsx,
  pptx,
  none,
}

PreviewKind previewKindFor(String name, String mimeType) {
  final lower = name.toLowerCase();
  if (lower == '.env') return PreviewKind.text;
  final ext = lower.contains('.') ? lower.split('.').last : '';
  if (videoExtensions.contains(ext) || mimeType.toLowerCase().startsWith('video/')) {
    return PreviewKind.video;
  }
  switch (ext) {
    case 'png':
    case 'jpg':
    case 'jpeg':
    case 'gif':
    case 'webp':
    case 'bmp':
      return PreviewKind.image;
    case 'heic':
    case 'heif':
      return PreviewKind.heic;
    case 'pdf':
      return PreviewKind.pdf;
    case 'md':
    case 'markdown':
      return PreviewKind.markdown;
    case 'csv':
    case 'tsv':
      return PreviewKind.csv;
    case 'json':
      return PreviewKind.json;
    case 'txt':
    case 'log':
    case 'yaml':
    case 'yml':
    case 'env':
    case 'ini':
    case 'toml':
    case 'xml':
    case 'html':
    case 'htm':
      return PreviewKind.text;
    case 'docx':
      return PreviewKind.docx;
    case 'xlsx':
      return PreviewKind.xlsx;
    case 'pptx':
      return PreviewKind.pptx;
  }
  if (mimeType.startsWith('image/')) return PreviewKind.image;
  if (mimeType == 'application/pdf') return PreviewKind.pdf;
  if (mimeType.startsWith('text/')) return PreviewKind.text;
  return PreviewKind.none;
}

/// Decodes UTF-8 text, replacing malformed bytes instead of failing.
String decodeText(Uint8List bytes) => utf8.decode(bytes, allowMalformed: true);

String prettyJson(String raw) {
  try {
    return const JsonEncoder.withIndent('  ').convert(jsonDecode(raw));
  } catch (_) {
    return raw;
  }
}

List<List<String>> parseCsv(String raw, {String delimiter = ','}) {
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;
  for (var i = 0; i < raw.length; i++) {
    final ch = raw[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < raw.length && raw[i + 1] == '"') {
          field.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        field.write(ch);
      }
      continue;
    }
    if (ch == '"') {
      inQuotes = true;
    } else if (ch == delimiter) {
      row.add(field.toString());
      field.clear();
    } else if (ch == '\n') {
      row.add(field.toString());
      field.clear();
      if (row.length > 1 || row.first.isNotEmpty) rows.add(row);
      row = <String>[];
    } else if (ch != '\r') {
      field.write(ch);
    }
  }
  if (field.isNotEmpty || row.isNotEmpty) {
    row.add(field.toString());
    if (row.length > 1 || row.first.isNotEmpty) rows.add(row);
  }
  return rows;
}

String _decodeXmlEntities(String input) => input
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&#39;', "'")
    .replaceAll('&amp;', '&')
    .replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
  final code = int.tryParse(m.group(1)!, radix: 16);
  return code == null ? m.group(0)! : String.fromCharCode(code);
});

/// Caps for Office documents treated as untrusted input: a zip bomb must not
/// exhaust memory before the preview gives up.
const int _maxZipEntries = 2000;
const int _maxZipEntryBytes = 64 * 1024 * 1024;
const int _maxZipTotalBytes = 128 * 1024 * 1024;

Archive? _openZip(Uint8List bytes) {
  try {
    final archive = ZipDecoder().decodeBytes(bytes, verify: false);
    if (archive.files.length > _maxZipEntries) return null;
    var total = 0;
    for (final file in archive.files) {
      final size = file.size;
      if (size < 0 || size > _maxZipEntryBytes) return null;
      total += size;
      if (total > _maxZipTotalBytes) return null;
    }
    return archive;
  } catch (_) {
    return null;
  }
}

String? _zipText(Archive archive, String name) {
  final file = archive.files.where((f) => f.name == name).firstOrNull;
  if (file == null) return null;
  return utf8.decode(file.content, allowMalformed: true);
}

/// Extracts paragraph text from a Word document (`word/document.xml`).
List<String> extractDocxParagraphs(Uint8List bytes) {
  final archive = _openZip(bytes);
  if (archive == null) return const [];
  final xml = _zipText(archive, 'word/document.xml');
  if (xml == null) return const [];
  final out = <String>[];
  for (final chunk in xml.split('</w:p>')) {
    final buf = StringBuffer();
    final textRuns = RegExp(r'<w:t[^>]*>([\s\S]*?)</w:t>').allMatches(chunk);
    for (final m in textRuns) {
      buf.write(_decodeXmlEntities(m.group(1)!));
    }
    if (buf.isNotEmpty) out.add(buf.toString());
  }
  return out;
}

String _cellText(String cellXml, List<String> shared) {
  if (cellXml.contains('t="inlineStr"') || cellXml.contains('<is>')) {
    final t = RegExp(r'<t[^>]*>([\s\S]*?)</t>').firstMatch(cellXml);
    return t == null ? '' : _decodeXmlEntities(t.group(1)!);
  }
  final v = RegExp(r'<v[^>]*>([\s\S]*?)</v>').firstMatch(cellXml);
  if (v == null) return '';
  final raw = _decodeXmlEntities(v.group(1)!.trim());
  if (cellXml.contains('t="s"')) {
    final index = int.tryParse(raw);
    if (index != null && index >= 0 && index < shared.length) return shared[index];
  }
  return raw;
}

/// Extracts the first worksheet of a workbook as rows of cell text.
List<List<String>> extractXlsxRows(Uint8List bytes) {
  final archive = _openZip(bytes);
  if (archive == null) return const [];
  final shared = <String>[];
  final sharedXml = _zipText(archive, 'xl/sharedStrings.xml');
  if (sharedXml != null) {
    for (final si in RegExp(r'<si>([\s\S]*?)</si>').allMatches(sharedXml)) {
      final parts = RegExp(r'<t[^>]*>([\s\S]*?)</t>')
          .allMatches(si.group(1)!)
          .map((m) => _decodeXmlEntities(m.group(1)!))
          .join();
      shared.add(parts);
    }
  }
  final sheetNames = archive.files
      .map((f) => f.name)
      .where((n) => RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(n))
      .toList()
    ..sort();
  if (sheetNames.isEmpty) return const [];
  final sheetXml = _zipText(archive, sheetNames.first);
  if (sheetXml == null) return const [];
  final rows = <List<String>>[];
  for (final rowMatch in RegExp(r'<row[^>]*>([\s\S]*?)</row>').allMatches(sheetXml)) {
    final cells = <String>[];
    for (final cell in RegExp(r'<c[ >][\s\S]*?</c>|<c[^>]*/>').allMatches(rowMatch.group(1)!)) {
      cells.add(_cellText(cell.group(0)!, shared));
    }
    if (cells.any((c) => c.isNotEmpty)) rows.add(cells);
  }
  return rows;
}

/// Extracts the text of every slide in a PowerPoint deck.
List<String> extractPptxSlides(Uint8List bytes) {
  final archive = _openZip(bytes);
  if (archive == null) return const [];
  final slides = archive.files
      .map((f) => f.name)
      .where((n) => RegExp(r'^ppt/slides/slide\d+\.xml$').hasMatch(n))
      .toList()
    ..sort((a, b) {
      int num(String s) => int.tryParse(RegExp(r'(\d+)\.xml$').firstMatch(s)!.group(1)!) ?? 0;
      return num(a).compareTo(num(b));
    });
  final out = <String>[];
  for (final slide in slides) {
    final xml = _zipText(archive, slide);
    if (xml == null) continue;
    final texts = RegExp(r'<a:t>([\s\S]*?)</a:t>')
        .allMatches(xml)
        .map((m) => _decodeXmlEntities(m.group(1)!))
        .where((t) => t.trim().isNotEmpty)
        .toList();
    out.add(texts.join(' '));
  }
  return out;
}

/// Renders a conservative subset of Markdown locally: headings, lists, code
/// fences, block quotes and inline bold/italic/code.
Widget buildMarkdown(BuildContext context, String source) {
  final theme = Theme.of(context);
  final blocks = <Widget>[];
  final lines = source.split('\n');
  var i = 0;
  while (i < lines.length) {
    final line = lines[i];
    if (line.trimLeft().startsWith('```')) {
      final code = <String>[];
      i++;
      while (i < lines.length && !lines[i].trimLeft().startsWith('```')) {
        code.add(lines[i]);
        i++;
      }
      i++;
      blocks.add(Container(
        width: double.infinity,
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(jidarRadiusMd),
          border: Border.all(color: theme.colorScheme.outlineVariant),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SelectableText(
            code.join('\n'),
            style: TextStyle(fontFamily: 'monospace', fontSize: 12.5, color: theme.colorScheme.onSurface),
          ),
        ),
      ));
      continue;
    }
    final heading = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(line);
    if (heading != null) {
      final level = heading.group(1)!.length;
      final style = switch (level) {
        1 => theme.textTheme.headlineSmall,
        2 => theme.textTheme.titleLarge,
        3 => theme.textTheme.titleMedium,
        _ => theme.textTheme.titleSmall,
      };
      blocks.add(Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 2),
        child: Text.rich(_inlineSpans(heading.group(2)!, style, theme)),
      ));
      i++;
      continue;
    }
    if (RegExp(r'^\s*[-*+]\s+').hasMatch(line)) {
      blocks.add(Padding(
        padding: const EdgeInsets.only(left: 8, top: 1, bottom: 1),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('•  '),
            Expanded(child: Text.rich(_inlineSpans(line.replaceFirst(RegExp(r'^\s*[-*+]\s+'), ''), null, theme))),
          ],
        ),
      ));
      i++;
      continue;
    }
    if (RegExp(r'^\s*\d+\.\s+').hasMatch(line)) {
      final marker = RegExp(r'^\s*(\d+)\.\s+').firstMatch(line)!.group(1)!;
      blocks.add(Padding(
        padding: const EdgeInsets.only(left: 8, top: 1, bottom: 1),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$marker.  '),
            Expanded(
              child: Text.rich(
                _inlineSpans(line.replaceFirst(RegExp(r'^\s*\d+\.\s+'), ''), null, theme),
              ),
            ),
          ],
        ),
      ));
      i++;
      continue;
    }
    if (line.trimLeft().startsWith('> ')) {
      blocks.add(Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.only(left: 10),
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(color: theme.colorScheme.primary.withValues(alpha: 0.45), width: 3),
          ),
        ),
        child: Text.rich(_inlineSpans(line.trimLeft().substring(2), null, theme)),
      ));
      i++;
      continue;
    }
    if (line.trim().isEmpty) {
      blocks.add(const SizedBox(height: 6));
      i++;
      continue;
    }
    blocks.add(Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Text.rich(_inlineSpans(line, null, theme)),
    ));
    i++;
  }
  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: blocks);
}

TextSpan _inlineSpans(String text, TextStyle? base, ThemeData theme) {
  final spans = <InlineSpan>[];
  final pattern = RegExp(r'`([^`]+)`|\*\*([^*]+)\*\*|\*([^*]+)\*|_([^_]+)_');
  var index = 0;
  for (final m in pattern.allMatches(text)) {
    if (m.start > index) spans.add(TextSpan(text: text.substring(index, m.start)));
    if (m.group(1) != null) {
      spans.add(TextSpan(
        text: m.group(1),
        style: TextStyle(fontFamily: 'monospace', background: Paint()..color = theme.colorScheme.surfaceContainerHighest),
      ));
    } else if (m.group(2) != null) {
      spans.add(TextSpan(text: m.group(2), style: const TextStyle(fontWeight: FontWeight.bold)));
    } else {
      spans.add(TextSpan(text: m.group(3) ?? m.group(4), style: const TextStyle(fontStyle: FontStyle.italic)));
    }
    index = m.end;
  }
  if (index < text.length) spans.add(TextSpan(text: text.substring(index)));
  return TextSpan(style: base ?? theme.textTheme.bodyMedium, children: spans);
}
