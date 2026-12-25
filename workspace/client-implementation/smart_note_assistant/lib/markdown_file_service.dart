import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart' as share;

typedef MarkdownOpenDialog = Future<XFile?> Function({
  required List<XTypeGroup> acceptedTypeGroups,
});

typedef MarkdownSaveDialog = Future<FileSaveLocation?> Function({
  required List<XTypeGroup> acceptedTypeGroups,
  required String? suggestedName,
});

typedef MarkdownShareDialog = Future<share.ShareResult> Function(
  share.ShareParams params,
);
typedef MarkdownTemporaryDirectory = Future<Directory> Function();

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
    Rect? sharePositionOrigin,
  });
}

class PlatformMarkdownFileService implements MarkdownFileService {
  const PlatformMarkdownFileService()
    : openFileDialog = openFile,
      saveLocationDialog = getSaveLocation,
      shareDialog = null,
      temporaryDirectory = null;

  const PlatformMarkdownFileService.withDialogs({
    required this.openFileDialog,
    required this.saveLocationDialog,
    this.shareDialog,
    this.temporaryDirectory,
  });

  static const _markdownType = XTypeGroup(
    label: 'Markdown',
    extensions: ['md', 'markdown'],
    uniformTypeIdentifiers: [
      'net.daringfireball.markdown',
      'public.plain-text',
    ],
  );

  final MarkdownOpenDialog openFileDialog;
  final MarkdownSaveDialog saveLocationDialog;
  final MarkdownShareDialog? shareDialog;
  final MarkdownTemporaryDirectory? temporaryDirectory;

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
    Rect? sharePositionOrigin,
  }) async {
    if (Platform.isAndroid || Platform.isIOS) {
      final directory = await (temporaryDirectory ?? getTemporaryDirectory)();
      final outputPath = _withMarkdownExtension(
        p.join(directory.path, suggestedName),
      );
      await File(outputPath)
          .writeAsString(contents, encoding: utf8, flush: true);
      final result = await (shareDialog ?? share.SharePlus.instance.share)(
        share.ShareParams(
          files: [
            XFile(
              outputPath,
              mimeType: 'text/markdown',
              name: p.basename(outputPath),
            ),
          ],
          sharePositionOrigin: sharePositionOrigin,
          title: p.basename(outputPath),
          subject: p.basename(outputPath),
        ),
      );
      return result.status != share.ShareResultStatus.dismissed;
    }

    final location = await saveLocationDialog(
      acceptedTypeGroups: [_markdownType],
      suggestedName: suggestedName,
    );
    if (location == null) {
      return false;
    }
    final outputPath = _withMarkdownExtension(location.path);
    await File(outputPath).writeAsString(contents, encoding: utf8, flush: true);
    return true;
  }

  String _withMarkdownExtension(String path) =>
      p.extension(path).isEmpty ? '$path.md' : path;
}
