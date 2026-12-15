import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import 'web_file_actions.dart';

/// Opens PDF reports in the phone's own PDF app (Google Drive, Files, a PDF
/// reader). This replaces the in-app PDF viewer package to keep the app small.
class PdfOpener {
  static Future<void> openFile(File file) async {
    final result = await OpenFilex.open(file.path, type: 'application/pdf');
    if (result.type == ResultType.done) return;
    throw Exception(
      result.type == ResultType.noAppToOpen
          ? 'No PDF app found on this phone. Install Google Drive or a PDF reader to view reports.'
          : 'Unable to open this PDF.',
    );
  }

  static Future<void> openBytes(Uint8List bytes, String fileName) async {
    if (kIsWeb) {
      // Desktop browser: open the PDF in a new tab.
      WebFileActions.openPdf(bytes, fileName);
      return;
    }
    final directory = await getTemporaryDirectory();
    final safeName = fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final name = safeName.toLowerCase().endsWith('.pdf') ? safeName : '$safeName.pdf';
    final file = File('${directory.path}/$name');
    await file.writeAsBytes(bytes, flush: true);
    await openFile(file);
  }
}
