import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Local file cache for the Google account avatar.
///
/// The avatar URL is the cache key: when the account or the avatar URL
/// changes, the key changes and the new image is fetched, while stale files
/// are pruned. Settings therefore shows the picture instantly from disk
/// instead of reloading it from Google on every open, and it keeps working
/// offline.
class AvatarCache {
  AvatarCache({Directory? directory, Future<Uint8List?> Function(String url)? fetch})
      : _directory = directory,
        _fetch = fetch ?? _download;

  final Directory? _directory;
  final Future<Uint8List?> Function(String url) _fetch;

  static final Map<String, Uint8List> _memory = <String, Uint8List>{};

  static String keyFor(String url) {
    int hash = 0x811c9dc5;
    for (final int unit in url.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return 'avatar-${hash.toRadixString(16)}';
  }

  Future<Directory> _dir() async {
    final Directory base =
        _directory ?? await getApplicationSupportDirectory();
    final Directory dir = Directory('${base.path}/avatar_cache');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Cached bytes for [url], downloading and storing them on first use.
  /// Returns null when offline with nothing cached (caller shows initials).
  Future<Uint8List?> bytes(String url) async {
    final String key = keyFor(url);
    final Uint8List? hit = _memory[key];
    if (hit != null) return hit;
    try {
      final Directory dir = await _dir();
      final File file = File('${dir.path}/$key.img');
      if (await file.exists()) {
        final Uint8List data = await file.readAsBytes();
        if (data.isNotEmpty) {
          _memory[key] = data;
          return data;
        }
      }
      final Uint8List? data = await _fetch(url);
      if (data == null || data.isEmpty) return null;
      _memory[key] = data;
      await file.writeAsBytes(data, flush: true);
      await _prune(dir, keep: key);
      return data;
    } catch (_) {
      return null;
    }
  }

  /// Removes cached avatars for other URLs (account/avatar changed).
  Future<void> _prune(Directory dir, {required String keep}) async {
    try {
      await for (final FileSystemEntity e in dir.list()) {
        if (e is File && !e.path.endsWith('/$keep.img')) {
          await e.delete();
        }
      }
      _memory.removeWhere((String k, Uint8List _) => k != keep);
    } catch (_) {}
  }

  static Future<Uint8List?> _download(String url) async {
    final http.Response response = await http
        .get(Uri.parse(url))
        .timeout(const Duration(seconds: 15));
    return response.statusCode == 200 ? response.bodyBytes : null;
  }
}
