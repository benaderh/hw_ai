import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Play Asset Delivery pack names (matching Android dynamic feature modules)
enum PadPack {
  fonts('pack_fonts', essential: true),
  hi('pack_hi', essential: true),
  wi('pack_wi', essential: true),
  haAudio('pack_ha_audio', essential: false),
  waAudio('pack_wa_audio', essential: false),
  xls('pack_xls', essential: true);

  const PadPack(this.name, {required this.essential});
  final String name;
  final bool essential;

  static PadPack fromName(String name) {
    return PadPack.values.firstWhere(
      (e) => e.name == name,
      orElse: () => throw ArgumentError('Unknown pack: $name'),
    );
  }
}

/// Status of a PAD pack download
enum PadStatus {
  pending,
  downloading,
  completed,
  failed,
  cancelled,
  alreadyInstalled,
}

/// Progress update for PAD downloads
class PadProgress {
  final PadPack pack;
  final PadStatus status;
  final double progress;
  final int bytesDownloaded;
  final int totalBytes;
  final String? errorMessage;

  PadProgress({
    required this.pack,
    required this.status,
    this.progress = 0.0,
    this.bytesDownloaded = 0,
    this.totalBytes = 0,
    this.errorMessage,
  });

  factory PadProgress.fromJson(Map<String, dynamic> json) {
    return PadProgress(
      pack: PadPack.fromName(json['pack'] as String),
      status: PadStatus.values.firstWhere(
        (e) => e.name == json['status'],
        orElse: () => PadStatus.pending,
      ),
      progress: (json['progress'] as num).toDouble(),
      bytesDownloaded: json['bytesDownloaded'] as int? ?? 0,
      totalBytes: json['totalBytes'] as int? ?? 0,
      errorMessage: json['errorMessage'] as String?,
    );
  }

  bool get isComplete => status == PadStatus.completed || status == PadStatus.alreadyInstalled;
  bool get isError => status == PadStatus.failed;
}

/// Service for managing Play Asset Delivery packs
class PadService {
  PadService._();
  static final PadService instance = PadService._();

  static const MethodChannel _methodChannel = MethodChannel('com.recitequran.app/pad');
  static const EventChannel _eventChannel = EventChannel('com.recitequran.app/pad_progress');

  StreamController<PadProgress>? _progressController;
  StreamSubscription<dynamic>? _eventSubscription;
  final Map<PadPack, String> _packPaths = {};
  bool _isInitialized = false;

  /// Initialize the service and start listening for progress events
  Future<void> initialize() async {
    if (_isInitialized) return;
    _progressController = StreamController<PadProgress>.broadcast();
    _eventSubscription = _eventChannel.receiveBroadcastStream().listen(
      (event) {
        try {
          final map = jsonDecode(event as String) as Map<String, dynamic>;
          final progress = PadProgress.fromJson(map);
          _packPaths[progress.pack] = map['path'] as String? ?? '';
          _progressController?.add(progress);
        } catch (e) {
          debugPrint('PadService: Error parsing progress event: $e');
        }
      },
      onError: (e) => debugPrint('PadService: Event channel error: $e'),
    );
    _isInitialized = true;
  }

  /// Stream of download progress updates
  Stream<PadProgress> get progressStream => _progressController?.stream ?? const Stream.empty();

  /// Check if a pack is installed
  Future<bool> isPackInstalled(PadPack pack) async {
    try {
      final result = await _methodChannel.invokeMethod('isPackInstalled', {'packName': pack.name});
      return result as bool? ?? false;
    } catch (e) {
      debugPrint('PadService: Error checking pack ${pack.name}: $e');
      return false;
    }
  }

  /// Get the local filesystem path for an installed pack
  Future<String?> getPackPath(PadPack pack) async {
    if (_packPaths.containsKey(pack)) {
      return _packPaths[pack];
    }
    try {
      final result = await _methodChannel.invokeMethod('getPackPath', {'packName': pack.name});
      final path = result as String?;
      if (path != null && path.isNotEmpty) {
        _packPaths[pack] = path;
      }
      return path;
    } catch (e) {
      debugPrint('PadService: Error getting path for ${pack.name}: $e');
      return null;
    }
  }

  /// Request download of a single pack
  Future<void> requestPack(PadPack pack) async {
    try {
      await _methodChannel.invokeMethod('requestPack', {'packName': pack.name});
    } catch (e) {
      debugPrint('PadService: Error requesting pack ${pack.name}: $e');
      rethrow;
    }
  }

  /// Request download of all essential packs
  Future<void> requestEssentialPacks() async {
    try {
      await _methodChannel.invokeMethod('requestEssentialPacks');
    } catch (e) {
      debugPrint('PadService: Error requesting essential packs: $e');
      rethrow;
    }
  }

  /// Get list of installed packs
  Future<List<PadPack>> getInstalledPacks() async {
    try {
      final result = await _methodChannel.invokeMethod('getInstalledPacks');
      final List<String> names = List<String>.from(result as List);
      return names.map((n) => PadPack.fromName(n)).toList();
    } catch (e) {
      debugPrint('PadService: Error getting installed packs: $e');
      return [];
    }
  }

  /// Get list of missing essential packs
  Future<List<PadPack>> getMissingEssentialPacks() async {
    try {
      final result = await _methodChannel.invokeMethod('getMissingEssentialPacks');
      final List<String> names = List<String>.from(result as List);
      return names.map((n) => PadPack.fromName(n)).toList();
    } catch (e) {
      debugPrint('PadService: Error getting missing essential packs: $e');
      return [];
    }
  }

  /// Cancel all ongoing downloads
  Future<void> cancelAll() async {
    try {
      await _methodChannel.invokeMethod('cancelAll');
    } catch (e) {
      debugPrint('PadService: Error canceling downloads: $e');
    }
  }

  /// Get path for page images (Hafs or Warsh)
  Future<String?> getPagesPath({bool hafs = true}) async {
    final pack = hafs ? PadPack.hi : PadPack.wi;
    final path = await getPackPath(pack);
    if (path != null) {
      // Pages are in HI/ or WI/ subdirectory inside the pack
      return '$path/${hafs ? 'HI' : 'WI'}';
    }
    return null;
  }

  /// Get path for audio files (Hafs or Warsh)
  Future<String?> getAudioPath({bool hafs = true}) async {
    final pack = hafs ? PadPack.haAudio : PadPack.waAudio;
    final path = await getPackPath(pack);
    if (path != null) {
      return '$path/${hafs ? 'HA' : 'WA'}';
    }
    return null;
  }

  /// Get path for fonts
  Future<String?> getFontsPath() async {
    final path = await getPackPath(PadPack.fonts);
    if (path != null) {
      return '$path/font';
    }
    return null;
  }

  /// Get path for XLS timing files
  Future<String?> getXlsPath() async {
    final path = await getPackPath(PadPack.xls);
    return path;
  }

  /// Dispose resources
  void dispose() {
    _eventSubscription?.cancel();
    _progressController?.close();
    _isInitialized = false;
  }
}