import 'dart:typed_data';

class WebFileActions {
  static bool openPdf(Uint8List bytes, String fileName) => false;

  static bool download(Uint8List bytes, String fileName, {String mimeType = 'application/pdf'}) => false;
}
