import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show Offset, Rect;

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

class WarshAyahPolygon {
  final int surah;
  final int ayah;
  final double markerX;
  final double markerY;
  final List<Offset> points;

  const WarshAyahPolygon({
    required this.surah,
    required this.ayah,
    required this.markerX,
    required this.markerY,
    required this.points,
  });
}

class WarshPageGeometry {
  final Rect viewBox;
  final List<WarshAyahPolygon> ayahs;

  const WarshPageGeometry({
    required this.viewBox,
    required this.ayahs,
  });
}

/// Manages downloading, extracting, and querying vector SVG + ayah polygon
/// data for the Warsh ('warsh-kfqc') Mushaf.
class WarshSvgService {
  WarshSvgService._();
  static final WarshSvgService instance = WarshSvgService._();

  static const String packUrl =
      'https://github.com/benaderh/Iqra/releases/download/packs-v1/pages_warsh_svg.tar.xz';
  static const int totalPages = 604;

  final ValueNotifier<bool> isReadyNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<double?> downloadProgressNotifier =
      ValueNotifier<double?>(null);

  String? _baseDirPath;
  Future<void>? _activeDownload;
  final Map<int, WarshPageGeometry> _geometryCache = {};
  Map<(int, int), int>? _ayahToPageIndex;

  bool get isReady => isReadyNotifier.value;
  bool get isDownloading => _activeDownload != null;

  Future<String> _getBaseDirPath() async {
    if (_baseDirPath != null) return _baseDirPath!;
    final supportDir = await getApplicationSupportDirectory();
    _baseDirPath = '${supportDir.path}/warsh_svg_pages';
    return _baseDirPath!;
  }

  /// Checks whether all 604 Warsh vector SVG and JSON files are installed.
  Future<bool> checkReady() async {
    try {
      final base = await _getBaseDirPath();
      final ready = File('$base/svg/001.svg').existsSync() &&
          File('$base/svg/604.svg').existsSync() &&
          File('$base/json/001.json').existsSync() &&
          File('$base/json/604.json').existsSync();
      isReadyNotifier.value = ready;
      return ready;
    } catch (_) {
      isReadyNotifier.value = false;
      return false;
    }
  }

  /// Returns the local SVG [File] for [page] (1..604), or null if not ready.
  File? getSvgFile(int page) {
    final base = _baseDirPath;
    if (base == null || page < 1 || page > totalPages) return null;
    final p = page.toString().padLeft(3, '0');
    final file = File('$base/svg/$p.svg');
    return file.existsSync() ? file : null;
  }

  /// Downloads and extracts `pages_warsh_svg.tar.xz` with HTTP Range resume.
  /// Single-flight: concurrent callers await the same in-progress download.
  Future<void> downloadAndInstall() {
    if (_activeDownload != null) return _activeDownload!;
    final future = _doDownloadAndInstall().whenComplete(() {
      _activeDownload = null;
    });
    _activeDownload = future;
    return future;
  }

  Future<void> _doDownloadAndInstall() async {
    if (await checkReady()) {
      downloadProgressNotifier.value = null;
      return;
    }

    final baseDirPath = await _getBaseDirPath();
    final supportDir = await getApplicationSupportDirectory();
    final archiveFile = File('${supportDir.path}/pages_warsh_svg.tar.xz');
    final partFile = File('${supportDir.path}/pages_warsh_svg.tar.xz.part');

    downloadProgressNotifier.value = 0.0;
    try {
      await _downloadWithResume(packUrl, partFile, archiveFile);
      downloadProgressNotifier.value = -1.0; // Extracting
      await Isolate.run(() => _extractTarXz(archiveFile.path, baseDirPath));
      if (archiveFile.existsSync()) {
        try {
          await archiveFile.delete();
        } catch (_) {}
      }
      await checkReady();
    } finally {
      downloadProgressNotifier.value = null;
    }
  }

  Future<void> _downloadWithResume(
    String url,
    File partFile,
    File targetFile,
  ) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      var existingBytes = partFile.existsSync() ? partFile.lengthSync() : 0;
      final request = await client.getUrl(Uri.parse(url));
      if (existingBytes > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$existingBytes-');
      }
      final response = await request.close();

      if (response.statusCode == HttpStatus.requestedRangeNotSatisfiable) {
        if (partFile.existsSync()) {
          await partFile.rename(targetFile.path);
          return;
        }
      }

      final isPartial = response.statusCode == HttpStatus.partialContent;
      if (response.statusCode != HttpStatus.ok && !isPartial) {
        throw HttpException(
          'HTTP ${response.statusCode} while downloading Warsh pack',
          uri: Uri.parse(url),
        );
      }

      if (!isPartial) {
        existingBytes = 0;
      }

      final contentLength = response.contentLength;
      final totalBytes =
          contentLength > 0 ? existingBytes + contentLength : -1;

      final sink = partFile.openWrite(
        mode: isPartial ? FileMode.append : FileMode.write,
      );
      var received = existingBytes;
      try {
        await for (final chunk in response) {
          sink.add(chunk);
          received += chunk.length;
          if (totalBytes > 0) {
            downloadProgressNotifier.value =
                (received / totalBytes).clamp(0.0, 1.0);
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      if (targetFile.existsSync()) {
        await targetFile.delete();
      }
      await partFile.rename(targetFile.path);
    } finally {
      client.close(force: true);
    }
  }

  static void _extractTarXz(String archivePath, String outDirPath) {
    final bytes = File(archivePath).readAsBytesSync();
    final tarBytes = XZDecoder().decodeBytes(bytes);
    final archive = TarDecoder().decodeBytes(tarBytes);

    final outDir = Directory(outDirPath);
    if (!outDir.existsSync()) {
      outDir.createSync(recursive: true);
    }

    for (final entry in archive) {
      if (!entry.isFile) continue;
      final normalized = entry.name.replaceAll('\\', '/').replaceFirst(RegExp(r'^\./'), '');
      if (normalized.isEmpty ||
          normalized.startsWith('/') ||
          normalized.contains('..')) {
        continue;
      }
      final outFile = File('$outDirPath/$normalized');
      outFile.parent.createSync(recursive: true);
      outFile.writeAsBytesSync(entry.content as List<int>, flush: false);
    }
  }

  static final RegExp _viewBoxRegex = RegExp(r'viewBox="([^"]+)"');

  /// Loads and caches the SVG viewBox and ayah polygons for [page] (1..604).
  Future<WarshPageGeometry?> loadPageGeometry(int page) async {
    if (page < 1 || page > totalPages) return null;
    final cached = _geometryCache[page];
    if (cached != null) return cached;

    final base = await _getBaseDirPath();
    final p = page.toString().padLeft(3, '0');
    final svgFile = File('$base/svg/$p.svg');
    final jsonFile = File('$base/json/$p.json');
    if (!svgFile.existsSync() || !jsonFile.existsSync()) return null;

    try {
      // Read up to 4096 bytes of the SVG to extract viewBox quickly.
      final raf = await svgFile.open();
      final headerBytes = await raf.read(4096);
      await raf.close();
      final header = utf8.decode(headerBytes, allowMalformed: true);
      final vbMatch = _viewBoxRegex.firstMatch(header);
      Rect viewBox = const Rect.fromLTWH(-53.8766, -213.6427, 345, 550);
      if (vbMatch != null) {
        final parts = vbMatch
            .group(1)!
            .trim()
            .split(RegExp(r'[\s,]+'))
            .map(double.tryParse)
            .toList();
        if (parts.length == 4 && parts.every((v) => v != null)) {
          viewBox = Rect.fromLTWH(parts[0]!, parts[1]!, parts[2]!, parts[3]!);
        }
      }

      final ayahs = <WarshAyahPolygon>[];
      if (jsonFile.existsSync()) {
        final jsonStr = await jsonFile.readAsString();
        final rawList = jsonDecode(jsonStr) as List<dynamic>;

        for (final item in rawList) {
          if (item is! Map<String, dynamic>) continue;
          final surah = (item['surahNumber'] as num?)?.toInt();
          final ayah = (item['ayahNumber'] as num?)?.toInt();
          if (surah == null || ayah == null) continue;
          final mx = (item['x'] as num?)?.toDouble() ?? 0.0;
          final my = (item['y'] as num?)?.toDouble() ?? 0.0;
          final polyStr = item['polygon'] as String? ?? '';
          final points = <Offset>[];
          for (final pair in polyStr.trim().split(RegExp(r'\s+'))) {
            final xy = pair.split(',');
            if (xy.length == 2) {
              final px = double.tryParse(xy[0]);
              final py = double.tryParse(xy[1]);
              if (px != null && py != null) {
                points.add(Offset(px, py));
              }
            }
          }
          if (points.length >= 3) {
            ayahs.add(WarshAyahPolygon(
              surah: surah,
              ayah: ayah,
              markerX: mx,
              markerY: my,
              points: points,
            ));
          }
        }
      }

      if (ayahs.isEmpty) {
        ayahs.addAll(_parseSvgPolygonsFallback(await svgFile.readAsString()));
      }

      final geom = WarshPageGeometry(viewBox: viewBox, ayahs: ayahs);
      _geometryCache[page] = geom;
      return geom;
    } catch (e) {
      debugPrint('WarshSvgService.loadPageGeometry($page) error: $e');
      return null;
    }
  }

  static final RegExp _svgAyahPathRegex = RegExp(
    r'<path[^>]*class="ayahPolygon"[^>]*>',
    caseSensitive: false,
  );
  static final RegExp _attrAyahRegex = RegExp(r'\bayah="(\d+)"');
  static final RegExp _attrSurahRegex = RegExp(r'\bsurah="(\d+)"');
  static final RegExp _attrDRegex = RegExp(r'\bd="([^"]+)"');
  static final RegExp _numPairRegex = RegExp(
    r'(-?\d+(?:\.\d+)?)\s+(-?\d+(?:\.\d+)?)',
  );

  static List<WarshAyahPolygon> _parseSvgPolygonsFallback(String svgText) {
    final result = <WarshAyahPolygon>[];
    for (final m in _svgAyahPathRegex.allMatches(svgText)) {
      final tag = m.group(0) ?? '';
      final s = int.tryParse(_attrSurahRegex.firstMatch(tag)?.group(1) ?? '');
      final a = int.tryParse(_attrAyahRegex.firstMatch(tag)?.group(1) ?? '');
      final d = _attrDRegex.firstMatch(tag)?.group(1);
      if (s == null || a == null || d == null) continue;
      final points = <Offset>[];
      for (final pm in _numPairRegex.allMatches(d)) {
        final px = double.tryParse(pm.group(1)!);
        final py = double.tryParse(pm.group(2)!);
        if (px != null && py != null) {
          points.add(Offset(px, py));
        }
      }
      if (points.length >= 3) {
        result.add(WarshAyahPolygon(
          surah: s,
          ayah: a,
          markerX: points.first.dx,
          markerY: points.first.dy,
          points: points,
        ));
      }
    }
    return result;
  }

  /// Finds the Warsh Mushaf page (1..604) containing ([surah], [ayah]).
  Future<int?> getPageForAyah(int surah, int ayah) async {
    if (_ayahToPageIndex == null) {
      final base = await _getBaseDirPath();
      if (!await checkReady()) return null;
      _ayahToPageIndex = await Isolate.run(() => _buildAyahIndex(base));
    }
    return _ayahToPageIndex?[(surah, ayah)];
  }

  /// Synchronously returns the first (surah, ayah) on [page] (1..604) if available.
  (int, int)? getFirstAyahOnPageSync(int page) {
    final ayahs = _getPageAyahsSync(page);
    if (ayahs == null || ayahs.isEmpty) return null;
    return (ayahs.first.surah, ayahs.first.ayah);
  }

  /// Synchronously checks whether ([surah], [ayah]) is on Warsh [page].
  bool isAyahOnPageSync({
    required int pageNumber,
    required int surah,
    required int ayah,
  }) {
    final ayahs = _getPageAyahsSync(pageNumber);
    if (ayahs == null) return false;
    return ayahs.any((a) => a.surah == surah && a.ayah == ayah);
  }

  List<WarshAyahPolygon>? _getPageAyahsSync(int page) {
    final cached = _geometryCache[page];
    if (cached != null) return cached.ayahs;
    final base = _baseDirPath;
    if (base == null || page < 1 || page > totalPages) return null;
    final p = page.toString().padLeft(3, '0');
    final jsonFile = File('$base/json/$p.json');
    if (!jsonFile.existsSync()) return null;
    try {
      final rawList = jsonDecode(jsonFile.readAsStringSync()) as List<dynamic>;
      final ayahs = <WarshAyahPolygon>[];
      for (final item in rawList) {
        if (item is! Map<String, dynamic>) continue;
        final s = (item['surahNumber'] as num?)?.toInt();
        final a = (item['ayahNumber'] as num?)?.toInt();
        if (s == null || a == null) continue;
        ayahs.add(WarshAyahPolygon(
          surah: s,
          ayah: a,
          markerX: (item['x'] as num?)?.toDouble() ?? 0.0,
          markerY: (item['y'] as num?)?.toDouble() ?? 0.0,
          points: const [],
        ));
      }
      return ayahs;
    } catch (_) {
      return null;
    }
  }

  static Map<(int, int), int> _buildAyahIndex(String baseDirPath) {
    final map = <(int, int), int>{};
    for (int page = 1; page <= totalPages; page++) {
      final p = page.toString().padLeft(3, '0');
      final f = File('$baseDirPath/json/$p.json');
      if (!f.existsSync()) continue;
      try {
        final list = jsonDecode(f.readAsStringSync()) as List<dynamic>;
        for (final item in list) {
          if (item is! Map<String, dynamic>) continue;
          final s = (item['surahNumber'] as num?)?.toInt();
          final a = (item['ayahNumber'] as num?)?.toInt();
          if (s != null && a != null) {
            map.putIfAbsent((s, a), () => page);
          }
        }
      } catch (_) {}
    }
    return map;
  }
}
