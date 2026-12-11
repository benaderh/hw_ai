import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

/// Supported Quran recitations for external images.
enum QuranRiwaya { hafs, warsh }

/// Service to locate and serve Quran page images (Hafs / Warsh)
/// from app-private `filesDir/QuranHW/` (preferred, permission-free)
/// or legacy `/storage/emulated/0/QuranHW/` / `/storage/emulated/0/QuranHB/`.
abstract final class QuranImageService {
  static const List<String> _legacyBasePaths = [
    '/storage/emulated/0/QuranHW',
    '/storage/emulated/0/QuranHB',
    '/sdcard/QuranHW',
    '/sdcard/QuranHB',
  ];

  static final List<String> _resolvedBasePaths = [];
  static bool _pathsInitialized = false;

  static List<String> get basePaths {
    if (_resolvedBasePaths.isNotEmpty) return _resolvedBasePaths;
    return _legacyBasePaths;
  }

  static final Map<int, File> _hafsCache = {};
  static final Map<int, File> _warshCache = {};
  static bool _hasScanned = false;

  /// Resolves app-private QuranHW path (via native QuranStorage & path_provider)
  /// before falling back to legacy external storage paths.
  static Future<void> initPaths() async {
    if (kIsWeb || _pathsInitialized) return;
    final ordered = <String>[];

    if (Platform.isAndroid) {
      try {
        const channel = MethodChannel('com.recitequran.app/launch_params');
        final nativePath = await channel.invokeMethod<String>('getQuranHwPath');
        if (nativePath != null && nativePath.isNotEmpty && !ordered.contains(nativePath)) {
          ordered.add(nativePath);
        }
      } catch (_) {}
    }

    try {
      final supportDir = await getApplicationSupportDirectory();
      final internalHw = '${supportDir.path}/QuranHW';
      if (!ordered.contains(internalHw)) {
        ordered.add(internalHw);
      }
    } catch (_) {}

    for (final p in _legacyBasePaths) {
      if (!ordered.contains(p)) ordered.add(p);
    }

    _resolvedBasePaths
      ..clear()
      ..addAll(ordered);
    _pathsInitialized = true;
    _hasScanned = false;
  }

  /// Ensures storage access: returns immediately if internal QuranHW already has images,
  /// otherwise requests scoped media/storage permission only on legacy Android (< 13).
  static Future<bool> ensurePermission() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      await initPaths();
      scanFolders();
      if (_hafsCache.isNotEmpty || _warshCache.isNotEmpty) {
        return true;
      }

      if (await Permission.storage.isGranted) return true;
      final resStorage = await Permission.storage.request();
      if (resStorage.isGranted) {
        _hasScanned = false;
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// Scans all candidate folders and populates image caches.
  static void scanFolders() {
    if (kIsWeb) return;
    _hafsCache.clear();
    _warshCache.clear();

    for (final base in basePaths) {
      final baseDir = Directory(base);
      if (!baseDir.existsSync()) continue;

      // Scan Hafs subdirectories: HI, HA, H, hafs, or base itself
      for (final sub in ['HI', 'HA', 'H', 'hafs', '']) {
        final dir = sub.isEmpty ? baseDir : Directory('$base/$sub');
        if (dir.existsSync()) {
          _scanDirectoryInto(dir, _hafsCache);
        }
      }

      // Scan Warsh subdirectories: WI, WA, W, warsh
      for (final sub in ['WI', 'WA', 'W', 'warsh']) {
        final dir = Directory('$base/$sub');
        if (dir.existsSync()) {
          _scanDirectoryInto(dir, _warshCache);
        }
      }
    }
    _hasScanned = true;
  }

  static void _scanDirectoryInto(Directory dir, Map<int, File> targetMap) {
    try {
      final files = dir.listSync();
      final pageRegex = RegExp(
        r'(?:p|page|)?0*(\d{1,3})\.(?:webp|jpg|jpeg|png)',
        caseSensitive: false,
      );
      for (final entity in files) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.isNotEmpty
            ? entity.uri.pathSegments.last
            : entity.path.split(Platform.pathSeparator).last;
        final match = pageRegex.firstMatch(name);
        if (match != null) {
          final pageNum = int.tryParse(match.group(1)!);
          if (pageNum != null && pageNum >= 1 && pageNum <= 608) {
            targetMap.putIfAbsent(pageNum, () => entity);
          }
        }
      }
    } catch (_) {}
  }

  /// Returns the image [File] for [page] (1..604) for [riwaya], or null if not present.
  static File? getPageImage(int page, {QuranRiwaya riwaya = QuranRiwaya.hafs}) {
    if (kIsWeb) return null;

    if (!_hasScanned) {
      scanFolders();
    }

    final cache = riwaya == QuranRiwaya.hafs ? _hafsCache : _warshCache;
    final cached = cache[page];
    if (cached != null && cached.existsSync()) {
      return cached;
    }

    final candidates = _buildDirectCandidates(page, riwaya);
    for (final path in candidates) {
      try {
        final f = File(path);
        if (f.existsSync() && f.lengthSync() > 1024) {
          cache[page] = f;
          return f;
        }
      } catch (_) {}
    }
    return null;
  }

  /// Checks whether images for [riwaya] are detected on this device.
  static bool hasExternalImages({QuranRiwaya riwaya = QuranRiwaya.hafs}) {
    if (kIsWeb) return false;
    if (!_hasScanned) {
      scanFolders();
    }
    final cache = riwaya == QuranRiwaya.hafs ? _hafsCache : _warshCache;
    if (cache.isNotEmpty) return true;

    return getPageImage(1, riwaya: riwaya) != null ||
        getPageImage(2, riwaya: riwaya) != null ||
        getPageImage(3, riwaya: riwaya) != null;
  }

  static List<String> _buildDirectCandidates(int page, QuranRiwaya riwaya) {
    final List<String> list = [];
    final folders = riwaya == QuranRiwaya.hafs
        ? const ['HI', 'HA', 'H', 'hafs', '']
        : const ['WI', 'WA', 'W', 'warsh', ''];
    final padded3 = page.toString().padLeft(3, '0');

    for (final base in basePaths) {
      for (final f in folders) {
        final dir = f.isEmpty ? base : '$base/$f';
        list.add('$dir/p$page.webp');
        list.add('$dir/p$padded3.webp');
        list.add('$dir/$page.webp');
        list.add('$dir/p$page.jpg');
        list.add('$dir/p$page.png');
        list.add('$dir/p$padded3.jpg');
        list.add('$dir/p$padded3.png');
        list.add('$dir/$page.jpg');
        list.add('$dir/$page.png');
        list.add('$dir/p$page.jpeg');
      }
    }
    return list;
  }
}
