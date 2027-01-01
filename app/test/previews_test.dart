import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jidar/previews.dart';
import 'package:material_ui/material_ui.dart';

Uint8List _zipOf(Map<String, String> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    final bytes = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  test('detects preview kinds by extension and mime type', () {
    expect(previewKindFor('notes.md', 'application/octet-stream'), PreviewKind.markdown);
    expect(previewKindFor('data.csv', 'text/plain'), PreviewKind.csv);
    expect(previewKindFor('config.json', 'text/plain'), PreviewKind.json);
    expect(previewKindFor('.env', 'text/plain'), PreviewKind.text);
    expect(previewKindFor('deploy.yaml', 'text/plain'), PreviewKind.text);
    expect(previewKindFor('contract.docx', 'application/octet-stream'), PreviewKind.docx);
    expect(previewKindFor('budget.xlsx', 'application/octet-stream'), PreviewKind.xlsx);
    expect(previewKindFor('pitch.pptx', 'application/octet-stream'), PreviewKind.pptx);
    expect(previewKindFor('photo.png', 'image/png'), PreviewKind.image);
    expect(previewKindFor('scan.pdf', 'application/pdf'), PreviewKind.pdf);
    expect(previewKindFor('clip.mp4', 'video/mp4'), PreviewKind.video);
    expect(previewKindFor('movie.mkv', 'application/octet-stream'), PreviewKind.video);
    expect(previewKindFor('stream.bin', 'video/webm'), PreviewKind.video);
    expect(previewKindFor('photo.heic', 'image/heic'), PreviewKind.heic);
  });

  test('parses csv with quotes, commas and newlines', () {
    final rows = parseCsv('name,note\n"Doe, John","line1\nline2"\n"say ""hi""",plain\n');
    expect(rows.length, 3);
    expect(rows[0], ['name', 'note']);
    expect(rows[1], ['Doe, John', 'line1\nline2']);
    expect(rows[2], ['say "hi"', 'plain']);
  });

  test('pretty prints json and falls back to raw text', () {
    expect(prettyJson('{"a":1}'), '{\n  "a": 1\n}');
    expect(prettyJson('not json'), 'not json');
  });

  test('extracts docx paragraphs from word/document.xml', () {
    final bytes = _zipOf({
      'word/document.xml':
          '<w:document><w:body><w:p><w:r><w:t>Hello</w:t></w:r><w:r><w:t xml:space="preserve"> world</w:t></w:r></w:p>'
          '<w:p><w:r><w:t>Second &amp; last</w:t></w:r></w:p></w:body></w:document>',
    });
    expect(extractDocxParagraphs(bytes), ['Hello world', 'Second & last']);
  });

  test('extracts xlsx rows using shared strings', () {
    final bytes = _zipOf({
      'xl/sharedStrings.xml':
          '<sst><si><t>Name</t></si><si><t>Amount</t></si><si><t>Rent</t></si></sst>',
      'xl/worksheets/sheet1.xml':
          '<worksheet><sheetData>'
          '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row>'
          '<row r="2"><c r="A2" t="s"><v>2</v></c><c r="B2"><v>1200</v></c></row>'
          '</sheetData></worksheet>',
    });
    final rows = extractXlsxRows(bytes);
    expect(rows.length, 2);
    expect(rows[0], ['Name', 'Amount']);
    expect(rows[1], ['Rent', '1200']);
  });

  test('extracts pptx slide text in order', () {
    final bytes = _zipOf({
      'ppt/slides/slide2.xml': '<p:sld><a:t>Second slide</a:t></p:sld>',
      'ppt/slides/slide1.xml': '<p:sld><a:t>Title</a:t><a:t>Body</a:t></p:sld>',
    });
    expect(extractPptxSlides(bytes), ['Title Body', 'Second slide']);
  });

  testWidgets('renders markdown headings, lists and inline formatting', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => buildMarkdown(
            context,
            '# Heading\n\n- first **bold** item\n- second `code` item\n\nParagraph with _emphasis_.',
          ),
        ),
      ),
    ));
    expect(find.textContaining('Heading'), findsOneWidget);
    expect(find.textContaining('first'), findsOneWidget);
    expect(find.textContaining('bold'), findsOneWidget);
  });
}
