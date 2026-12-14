import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Loads the app's bundled Arabic fonts into the test engine so widget
/// screenshots render real Arabic glyphs instead of tofu boxes.
///
/// The test renderer does not pick up pubspec fonts on its own; each family
/// must be registered with [FontLoader] using the exact family names the
/// theme references.
Future<void> loadAppFonts() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<void> load(String family, List<String> files) async {
    final FontLoader loader = FontLoader(family);
    for (final String file in files) {
      final Uint8List bytes = await File(file).readAsBytes();
      loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }

  await load('IBM Plex Sans Arabic', <String>[
    'google_fonts/IBMPlexSansArabic-Regular.ttf',
    'google_fonts/IBMPlexSansArabic-Medium.ttf',
  ]);
  await load('Reem Kufi', <String>[
    'google_fonts/ReemKufi-Medium.ttf',
    'google_fonts/ReemKufi-Bold.ttf',
  ]);
  // Material icons used by the screens under test.
  final String? flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null) {
    final File icons = File(
      '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
    if (icons.existsSync()) {
      final FontLoader loader = FontLoader('MaterialIcons');
      final Uint8List bytes = await icons.readAsBytes();
      loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
      await loader.load();
    }
  }
}
