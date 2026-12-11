import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'app_state.dart';

/// Manages downloading and verifying the Sherpa-ONNX speech recognition model
/// at runtime on native platforms (Android, iOS, Windows, macOS).
class AsrModelManager {
  AsrModelManager._();
  static final AsrModelManager instance = AsrModelManager._();

  static const String modelUrl =
      'https://huggingface.co/Tidzo/darten-zipformer-quran/resolve/main/zipformer_p_arabic_v3.int8.onnx';

  static const String modelFileName =
      'v2_zipformer_zipformer_p_arabic_v3.int8.onnx';

  static const int minValidBytes = 50 * 1024 * 1024; // 50 MB
  static const int expectedTotalBytes = 72705392; // ~72.7 MB

  static const List<String> externalModelPaths = [
    '/storage/emulated/0/QuranHW/zipformer_p_arabic_v3.int8.onnx',
    '/storage/emulated/0/QuranHW/v2_zipformer_zipformer_p_arabic_v3.int8.onnx',
    '/storage/emulated/0/QuranHB/zipformer_p_arabic_v3.int8.onnx',
    '/storage/emulated/0/QuranHB/v2_zipformer_zipformer_p_arabic_v3.int8.onnx',
    '/sdcard/QuranHW/zipformer_p_arabic_v3.int8.onnx',
    '/sdcard/QuranHW/v2_zipformer_zipformer_p_arabic_v3.int8.onnx',
    '/sdcard/QuranHB/zipformer_p_arabic_v3.int8.onnx',
    '/sdcard/QuranHB/v2_zipformer_zipformer_p_arabic_v3.int8.onnx',
  ];

  /// Checks whether the model is in internal QuranHW, external storage, or app support directory.
  Future<bool> isModelReady() async {
    if (kIsWeb) return false;
    try {
      final docDir = await getApplicationSupportDirectory();

      // 1. Check already-installed model in internal application support directory
      final file = File('${docDir.path}/$modelFileName');
      if (await file.exists() && (await file.length()) >= minValidBytes) {
        await _ensureCompatibilityLinks(file);
        return true;
      }

      // 2. Check internal QuranHW or external folders
      final candidatePaths = <String>[
        '${docDir.path}/QuranHW/zipformer_p_arabic_v3.int8.onnx',
        '${docDir.path}/QuranHW/$modelFileName',
        ...externalModelPaths,
      ];
      for (final extPath in candidatePaths) {
        final extFile = File(extPath);
        if (await extFile.exists()) {
          final len = await extFile.length();
          if (len >= minValidBytes) {
            if (await _ensureCopiedFromExternal(extFile)) {
              return true;
            }
          }
        }
      }
    } catch (_) {}
    return false;
  }

  /// Ensures all legacy engine lookup paths resolve to [sourceFile] without
  /// duplicating ~70 MB four times on disk (uses symlinks first, copy as fallback).
  Future<void> _ensureCompatibilityLinks(File sourceFile) async {
    try {
      final docDir = await getApplicationSupportDirectory();
      final docsDir = await getApplicationDocumentsDirectory();
      final aliasPaths = <String>[
        '${docDir.path}/$modelFileName',
        '${docDir.path}/zipformer_p_arabic_v3.int8.onnx',
        '${docsDir.path}/$modelFileName',
        '${docsDir.path}/zipformer_p_arabic_v3.int8.onnx',
      ];

      for (final aliasPath in aliasPaths) {
        if (aliasPath == sourceFile.path) continue;
        final link = Link(aliasPath);
        if (link.existsSync()) continue;
        final existingFile = File(aliasPath);
        if (await existingFile.exists()) {
          // Replace redundant real copies with lightweight symlinks when safe
          if ((await existingFile.length()) >= minValidBytes) {
            try {
              await existingFile.delete();
            } catch (_) {
              continue;
            }
          } else {
            await existingFile.delete();
          }
        }
        try {
          await link.create(sourceFile.path, recursive: true);
        } catch (_) {
          // Fallback if filesystem forbids symlinks (e.g. Windows without developer mode)
          if (!await existingFile.exists()) {
            await sourceFile.copy(aliasPath);
          }
        }
      }
    } catch (_) {}
  }

  Future<bool> _ensureCopiedFromExternal(File extFile) async {
    try {
      final docDir = await getApplicationSupportDirectory();
      final targetFile = File('${docDir.path}/$modelFileName');
      if (!await targetFile.exists() || (await targetFile.length()) < minValidBytes) {
        await extFile.copy(targetFile.path);
      }
      if (await targetFile.exists() && (await targetFile.length()) >= minValidBytes) {
        await _ensureCompatibilityLinks(targetFile);
        return true;
      }
    } catch (_) {}
    return false;
  }

  String? lastError;

  /// Downloads the ONNX model from Hugging Face with progress streaming,
  /// HTTP Range resume, single-flight guard, and atomic write (.tmp -> rename).
  Future<bool>? _activeDownload;

  Future<bool> downloadModel() {
    final existing = _activeDownload;
    if (existing != null) return existing;
    final future = _downloadModelImpl();
    _activeDownload = future;
    return future.whenComplete(() {
      if (identical(_activeDownload, future)) {
        _activeDownload = null;
      }
    });
  }

  Future<bool> _downloadModelImpl() async {
    if (kIsWeb) return false;
    lastError = null;
    http.Client? client;
    IOSink? sink;
    File? tmpFile;

    try {
      final docDir = await getApplicationSupportDirectory();
      final targetFile = File('${docDir.path}/$modelFileName');
      tmpFile = File('${docDir.path}/$modelFileName.tmp');

      int existingBytes = await tmpFile.exists() ? await tmpFile.length() : 0;

      client = http.Client();
      final uri = Uri.parse(modelUrl);
      http.Request buildRequest(int offset) {
        final req = http.Request('GET', uri);
        req.headers['User-Agent'] = 'IqraApp/1.0';
        if (offset > 0) {
          req.headers['Range'] = 'bytes=$offset-';
        }
        return req;
      }

      var response = await client
          .send(buildRequest(existingBytes))
          .timeout(const Duration(seconds: 30));

      if (response.statusCode == 416 && existingBytes >= minValidBytes) {
        await tmpFile.rename(targetFile.path);
        await _ensureCompatibilityLinks(targetFile);
        AppState.instance.completeModelDownload();
        return true;
      }

      if ((response.statusCode < 200 || response.statusCode >= 300) && existingBytes > 0) {
        await response.stream.drain<void>();
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
        existingBytes = 0;
        response = await client
            .send(buildRequest(0))
            .timeout(const Duration(seconds: 30));
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        lastError = 'HTTP ${response.statusCode}';
        AppState.instance.resetModelDownload();
        return false;
      }

      final bool append = response.statusCode == 206 && existingBytes > 0;
      if (!append && await tmpFile.exists()) {
        await tmpFile.delete();
      }
      final int startOffset = append ? existingBytes : 0;
      final int remainingBytes = response.contentLength ?? (expectedTotalBytes - startOffset);
      final int totalBytes = (startOffset + remainingBytes) > 0
          ? (startOffset + remainingBytes)
          : expectedTotalBytes;
      int receivedBytes = startOffset;

      AppState.instance.updateModelDownloadProgress(
        loaded: receivedBytes,
        total: totalBytes,
        fraction: totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 0.99) : 0.0,
      );

      sink = tmpFile.openWrite(mode: append ? FileMode.append : FileMode.write);
      await for (final chunk in response.stream) {
        sink.add(chunk);
        receivedBytes += chunk.length;
        AppState.instance.updateModelDownloadProgress(
          loaded: receivedBytes,
          total: totalBytes,
          fraction: totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 0.99) : 0.0,
        );
      }
      await sink.flush();
      await sink.close();
      sink = null;

      final len = await tmpFile.length();
      if (len < minValidBytes) {
        try {
          await tmpFile.delete();
        } catch (_) {}
        return false;
      }

      if (await targetFile.exists()) {
        try {
          await targetFile.delete();
        } catch (_) {}
      }
      await tmpFile.rename(targetFile.path);

      // Link fallback names and locations without duplicating 69 MB on disk
      await _ensureCompatibilityLinks(targetFile);

      AppState.instance.completeModelDownload();
      return true;
    } catch (e) {
      lastError = e.toString();
      AppState.instance.resetModelDownload();
      return false;
    } finally {
      try {
        await sink?.close();
      } catch (_) {}
      client?.close();
    }
  }
}
