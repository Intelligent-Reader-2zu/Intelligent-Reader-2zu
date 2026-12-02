import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_note_assistant/markdown_file_service.dart';

void main() {
  late Directory temporaryDirectory;

  setUp(() async {
    temporaryDirectory = await Directory.systemTemp.createTemp(
      'smart-note-markdown-files-',
    );
  });

  tearDown(() async {
    await temporaryDirectory.delete(recursive: true);
  });

  test('reads and writes UTF-8 Markdown through selected file paths', () async {
    final source = File(
      '${temporaryDirectory.path}${Platform.pathSeparator}研究笔记.md',
    );
    const sourceContents = '# 研究记录\n\n保留 **Markdown** 格式。\n';
    await source.writeAsString(sourceContents, encoding: utf8);
    final destination = File(
      '${temporaryDirectory.path}${Platform.pathSeparator}导出结果',
    );
    List<XTypeGroup>? openTypes;
    List<XTypeGroup>? saveTypes;
    String? capturedSuggestedName;
    final service = PlatformMarkdownFileService.withDialogs(
      openFileDialog: ({required acceptedTypeGroups}) async {
        openTypes = acceptedTypeGroups;
        return XFile(source.path);
      },
      saveLocationDialog:
          ({required acceptedTypeGroups, required suggestedName}) async {
            saveTypes = acceptedTypeGroups;
            capturedSuggestedName = suggestedName;
            return FileSaveLocation(destination.path);
          },
    );

    final imported = await service.pickMarkdownFile();
    expect(imported?.fileName, '研究笔记.md');
    expect(imported?.contents, sourceContents);
    expect(openTypes?.single.extensions, containsAll(['md', 'markdown']));

    final exported = await service.saveMarkdownFile(
      suggestedName: '研究笔记.md',
      contents: imported!.contents,
    );
    expect(exported, isTrue);
    expect(capturedSuggestedName, '研究笔记.md');
    expect(saveTypes?.single.extensions, containsAll(['md', 'markdown']));
    final exportedFile = File('${destination.path}.md');
    expect(await exportedFile.readAsString(encoding: utf8), sourceContents);
  });

  test('returns cancellation without reading or writing a file', () async {
    final service = PlatformMarkdownFileService.withDialogs(
      openFileDialog: ({required acceptedTypeGroups}) async => null,
      saveLocationDialog: ({
        required acceptedTypeGroups,
        required suggestedName,
      }) async => null,
    );

    expect(await service.pickMarkdownFile(), isNull);
    expect(
      await service.saveMarkdownFile(
        suggestedName: 'cancelled.md',
        contents: '# Cancelled',
      ),
      isFalse,
    );
  });
}
