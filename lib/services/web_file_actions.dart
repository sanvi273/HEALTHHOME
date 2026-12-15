// Opening and downloading files in the browser (Flutter web / desktop).
// On Android and iOS these functions do nothing; mobile screens keep using
// files on the phone.
export 'web/web_file_actions_stub.dart'
    if (dart.library.html) 'web/web_file_actions_web.dart';
