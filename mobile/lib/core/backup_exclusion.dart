import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

/// Keeps the app's files out of iCloud and iTunes backups (iPhone). The database is encrypted
/// and its key never leaves this phone, but the plan promises that phone cloud backups do not
/// carry the data at all. Android turns backup off in the manifest. Safe to call every start.
Future<void> excludeAppFilesFromBackup() async {
  try {
    final dir = await getApplicationSupportDirectory();
    await const MethodChannel('paisa_vault/files')
        .invokeMethod<void>('excludeFromBackup', dir.path);
  } on MissingPluginException {
    // Android and tests: nothing to do.
  } on PlatformException {
    // Never stop the app from starting over this.
  } catch (_) {}
}
