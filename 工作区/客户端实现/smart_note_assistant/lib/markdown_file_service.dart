import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;

typedef MarkdownOpenDialog = Future<XFile?> Function({
  required List<XTypeGroup> acceptedTypeGroups,
});

typedef MarkdownSaveDialog = Future<FileSaveLocation?> Function({
  required List<XTypeGroup> acceptedTypeGroups,
  required String? suggestedName,
});

class MarkdownImportFile {
  const MarkdownImportFile({required this.fileName, required this.contents});

  final String fileName;
  final String contents;
}

abstract interface class MarkdownFileService {
  Future<MarkdownImportFile?> pickMarkdownFile();

  Future<bool> saveMarkdownFile({
    required String suggestedName,
    required String contents,
  });
}

class PlatformMarkdownFileService implements MarkdownFileService {
  const PlatformMarkdownFileService()
    : openFileDialog = openFile,
      saveLocationDialog = getSaveLocation;

  const PlatformMarkdownFileService.withDialogs({
    required this.openFileDialog,
    required this.saveLocationDialog,
  });

  static const _markdownType = XTypeGroup(
    label: 'Markdown',
    extensions: ['md', 'markdown'],
  );

  final MarkdownOpenDialog openFileDialog;
  final MarkdownSaveDialog saveLocationDialog;

  @override
  Future<MarkdownImportFile?> pickMarkdownFile() async {
    final file = await openFileDialog(acceptedTypeGroups: [_markdownType]);
    if (file == null) {
      return null;
    }
    return MarkdownImportFile(
      fileName: p.basename(file.path),
      contents: await file.readAsString(),
    );
  }

  @override
  Future<bool> saveMarkdownFile({
    required String suggestedName,
    required String contents,
  }) async {
    final location = await saveLocationDialog(
      acceptedTypeGroups: [_markdownType],
      suggestedName: suggestedName,
    );
    if (location == null) {
      return false;
    }
    final outputPath = p.extension(location.path).isEmpty
        ? '${location.path}.md'
        : location.path;
    await File(outputPath).writeAsString(contents, encoding: utf8, flush: true);
    return true;
  }
}
