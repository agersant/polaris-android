import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

// Points the app's temporary and support folders at a fresh folder in the system temp directory, so
// code that saves state (the queue, the audio cache) runs in tests instead of failing on a missing plugin.
class TempDirPathProvider extends Fake with MockPlatformInterfaceMixin implements PathProviderPlatform {
  final Directory root = Directory.systemTemp.createTempSync('polaris_test_');

  @override
  Future<String?> getTemporaryPath() async => root.path;

  @override
  Future<String?> getApplicationSupportPath() async => root.path;

  @override
  Future<String?> getApplicationDocumentsPath() async => root.path;

  @override
  Future<String?> getApplicationCachePath() async => root.path;
}
