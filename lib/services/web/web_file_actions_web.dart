// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;
import 'dart:typed_data';

class WebFileActions {
  /// Opens a PDF in a new browser tab. Returns false if the browser blocked it.
  static bool openPdf(Uint8List bytes, String fileName) {
    final blob = html.Blob(<Object>[bytes], 'application/pdf');
    final url = html.Url.createObjectUrlFromBlob(blob);
    final opened = html.window.open(url, '_blank');
    // Keep the URL alive long enough for the new tab to load it.
    Future<void>.delayed(const Duration(minutes: 2), () => html.Url.revokeObjectUrl(url));
    // A blocked pop-up returns a closed window; fall back to a download.
    if (opened.closed ?? true) {
      return download(bytes, fileName);
    }
    return true;
  }

  /// Saves the file to the computer's Downloads folder.
  static bool download(Uint8List bytes, String fileName, {String mimeType = 'application/pdf'}) {
    final blob = html.Blob(<Object>[bytes], mimeType);
    final url = html.Url.createObjectUrlFromBlob(blob);
    final anchor = html.AnchorElement(href: url)
      ..download = fileName
      ..style.display = 'none';
    html.document.body?.append(anchor);
    anchor.click();
    anchor.remove();
    Future<void>.delayed(const Duration(seconds: 30), () => html.Url.revokeObjectUrl(url));
    return true;
  }
}
