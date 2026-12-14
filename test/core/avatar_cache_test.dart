import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:khutati/core/avatar_cache.dart';

void main() {
  test('avatar is downloaded once, then served from local cache', () async {
    final Directory dir =
        await Directory.systemTemp.createTemp('avatar_cache_test');
    addTearDown(() => dir.delete(recursive: true));
    int fetches = 0;
    AvatarCache cache() => AvatarCache(
          directory: dir,
          fetch: (String url) async {
            fetches++;
            return Uint8List.fromList(<int>[1, 2, 3]);
          },
        );

    expect(await cache().bytes('https://example.com/a.png'),
        <int>[1, 2, 3]);
    expect(fetches, 1);
    // Second open: memory/file hit, no new download.
    expect(await cache().bytes('https://example.com/a.png'),
        <int>[1, 2, 3]);
    expect(fetches, 1);

    // URL change (new account/avatar) refetches and prunes the old file.
    expect(await cache().bytes('https://example.com/b.png'),
        <int>[1, 2, 3]);
    expect(fetches, 2);
    final List<FileSystemEntity> files =
        await Directory('${dir.path}/avatar_cache').list().toList();
    expect(files.length, 1);
    expect(
      files.single.path,
      contains(AvatarCache.keyFor('https://example.com/b.png')),
    );
  });

  test('offline with no cache returns null for initials fallback', () async {
    final Directory dir =
        await Directory.systemTemp.createTemp('avatar_cache_test2');
    addTearDown(() => dir.delete(recursive: true));
    final AvatarCache cache = AvatarCache(
      directory: dir,
      fetch: (String url) async => null,
    );
    expect(await cache.bytes('https://example.com/none.png'), isNull);
  });
}
