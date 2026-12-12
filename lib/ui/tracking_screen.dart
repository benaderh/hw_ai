import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../core/highlighting_controller.dart';
import '../audio/quran_timing_service.dart';
import '../audio/quran_audio_service.dart';
import '../core/platform_utils.dart';
import 'widgets/dialogs/dialog_service.dart';
import '../core/app_state.dart';
import 'widgets/mic_bar.dart';
import '../mushaf/mushaf_view.dart';
import '../mushaf/external_mushaf_view.dart';
import '../mushaf/quran_image_service.dart';
import '../mushaf/warsh_svg_service.dart';
import '../verse_list/verse_list_view.dart';

/// Main interactive screen for real-time recitation tracking and reading.
/// Supports high-performance vector Mushaf and dedicated Verse List modes.
class TrackingScreen extends StatefulWidget {
  final HighlightingController controller;
  final bool isRecording;
  final bool isVoiceSearching;
  final String voiceSearchText;
  final ValueListenable<String>? voiceSearchTextNotifier;
  final VoidCallback onToggleRecord;
  final ValueChanged<bool>? onSetRecording;
  final VoidCallback onVoiceSearchToggle;
  final bool isLoadingEngine;
  final ValueNotifier<bool>? isVoiceSearchLoading;
  final VoiceSearchController? voiceSearchController;
  final void Function(int surah, int ayah)? onSelectVoiceCandidate;
  final ValueChanged<bool>? onVoiceSearchHoldChanged;
  final VoidCallback onClearBuffer;

  const TrackingScreen({
    super.key,
    required this.controller,
    required this.isRecording,
    required this.isVoiceSearching,
    this.voiceSearchText = '',
    this.voiceSearchTextNotifier,
    this.voiceSearchController,
    this.onSelectVoiceCandidate,
    this.onVoiceSearchHoldChanged,
    required this.onToggleRecord,
    this.onSetRecording,
    required this.onVoiceSearchToggle,
    this.isLoadingEngine = false,
    this.isVoiceSearchLoading,
    required this.onClearBuffer,
  });

  @override
  State<TrackingScreen> createState() => _TrackingScreenState();
}

class _TrackingScreenState extends State<TrackingScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const MethodChannel _lifecycleChannel =
      MethodChannel('com.recitequran.app/audio_lifecycle');

  final ValueNotifier<String> _voiceSearchNotifier = ValueNotifier('');
  final GlobalKey<VerseListViewState> _verseListKey =
      GlobalKey<VerseListViewState>();
  final ValueNotifier<bool> _isAutoScrolling = ValueNotifier<bool>(false);
  late final ValueNotifier<int> _surahNotifier;
  bool _showBars = true;
  bool _showAboutBtn = false;
  bool _pausedRecordingForListen = false;
  bool _pausedRecordingForLifecycle = false;
  QuranRiwaya _riwaya = QuranRiwaya.hafs;

  void _setRecording(bool enabled) {
    if (widget.onSetRecording != null) {
      widget.onSetRecording!(enabled);
    } else if (widget.isRecording != enabled) {
      widget.onToggleRecord();
    }
  }

  AppBannerInfo? _lastBanner;
  int? _lastAyah;
  int? _lastSurah;
  late final Listenable _screenThemeLanguageListenable;
  late final Listenable _bottomBarListenable;

  @override
  void initState() {
    super.initState();
    final app = AppState.instance;
    app.setListenMode(false);
    _riwaya = app.isWarsh ? QuranRiwaya.warsh : QuranRiwaya.hafs;
    _surahNotifier = ValueNotifier<int>(_effectiveSurah);
    _screenThemeLanguageListenable = Listenable.merge([
      app.themeNotifier,
      app.languageNotifier,
      app.mushafModeNotifier,
      app.listenModeNotifier,
      app.blurModeNotifier,
      app.riwayaNotifier,
    ]);
    _bottomBarListenable = Listenable.merge([
      app.themeNotifier,
      app.blurModeNotifier,
      app.currentMushafPage,
      _surahNotifier,
    ]);
    if (!PlatformCapabilities.isWeb) {
      WidgetsBinding.instance.addObserver(this);
      SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: [SystemUiOverlay.top, SystemUiOverlay.bottom],
      );
      unawaited(QuranImageService.ensurePermission().then((granted) {
        if (granted && mounted) {
          setState(() {});
        }
      }));
    }
    widget.controller.addListener(_onControllerUpdate);
    widget.controller.activeAyah.addListener(_onActiveAyahChanged);
    AppState.instance.mushafModeNotifier.addListener(_onMushafModeChanged);
    AppState.instance.currentMushafPage.addListener(_onMushafPageChanged);

    const MethodChannel('com.recitequran.app/launch_params')
        .setMethodCallHandler((call) async {
      if (call.method == 'onPageChangedFromNative') {
        final page = call.arguments as int?;
        if (page != null && page > 0 && page <= 604) {
          AppState.instance.currentMushafPage.value = page;
          AppState.instance.saveMushafPage(page);
          final first = MushafProvider.instance.getFirstAyahOnPage(page);
          if (first != null) {
            widget.controller.setTargetSurah(
              first.$1,
              preserveOtherSurahStates: true,
              clearTargetSurah: false,
            );
            widget.controller.setManualAyah(first.$1, first.$2);
            AppState.instance.saveLastPosition(first.$1, first.$2);
          }
        }
      } else if (call.method == 'onRiwayaChangedFromNative') {
        final riwayaStr = call.arguments as String?;
        if (riwayaStr != null && riwayaStr.isNotEmpty) {
          AppState.instance.setRiwaya(riwayaStr);
          if (mounted) {
            setState(() {
              _riwaya = AppState.instance.isWarsh
                  ? QuranRiwaya.warsh
                  : QuranRiwaya.hafs;
            });
          }
        }
      }
    });

    // Warm up Surah timings and Ayah 1 audio in memory/disk in the background for zero-latency instant play
    unawaited(QuranTimingService.instance
        .ensureSurahLoaded(widget.controller.targetSurah));
    if (!PlatformCapabilities.isWeb) {
      unawaited(QuranAudioService.ensureAyahDownloaded(
          widget.controller.targetSurah, 1));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (PlatformCapabilities.isWeb) return;

    final bool isDesktop = PlatformCapabilities.isDesktop;

    if (state == AppLifecycleState.detached) {
      QuranAudioService.instance.stop();
      if (widget.isRecording) widget.onToggleRecord();
      if (widget.isVoiceSearching) widget.onVoiceSearchToggle();
      return;
    }

    if (!isDesktop) {
      if (state == AppLifecycleState.resumed) {
        // Re-assert immersive sticky fullscreen mode whenever app regains focus or is resumed
        SystemChrome.setEnabledSystemUIMode(
          SystemUiMode.manual,
          overlays: [SystemUiOverlay.top, SystemUiOverlay.bottom],
        );
        if (_pausedRecordingForLifecycle &&
            !AppState.instance.isListenMode &&
            !widget.isRecording &&
            !widget.isVoiceSearching) {
          _pausedRecordingForLifecycle = false;
          _setRecording(true);
        }
      } else if (state == AppLifecycleState.paused ||
          state == AppLifecycleState.hidden) {
        if (widget.isRecording || QuranAudioService.instance.isSingleWordMode) {
          QuranAudioService.instance.stop();
        } else if (state == AppLifecycleState.paused) {
          // TODO(playstore-fgs): While FOREGROUND_SERVICE_MEDIA_PLAYBACK is disabled,
          // allow audio on screen-off/lock (like v1.2.0+22) and stop if user minimized app.
          if (defaultTargetPlatform == TargetPlatform.android) {
            unawaited(_checkAndStopAudioIfMinimized());
          } else if (defaultTargetPlatform != TargetPlatform.iOS) {
            QuranAudioService.instance.stop();
          }
        }
        // Suspend microphone recording when backgrounded/hidden (NOT on transient inactive/rotation)
        // and remember to resume it automatically on return in Read mode.
        if (widget.isRecording) {
          _pausedRecordingForLifecycle = true;
          _setRecording(false);
        }
        if (widget.isVoiceSearching) {
          widget.onVoiceSearchToggle();
        }
      }
    }
  }

  Future<void> _checkAndStopAudioIfMinimized() async {
    try {
      final isOffOrLocked =
          await _lifecycleChannel.invokeMethod<bool>('isScreenOffOrLocked') ??
              false;
      if (!isOffOrLocked) {
        await QuranAudioService.instance.stop();
      }
    } catch (_) {
      await QuranAudioService.instance.stop();
    }
  }

  @override
  void dispose() {
    AppState.instance.stopVerseAudio();
    AppState.instance.setListenMode(false);
    if (!PlatformCapabilities.isWeb) {
      WidgetsBinding.instance.removeObserver(this);
    }
    widget.controller.removeListener(_onControllerUpdate);
    widget.controller.activeAyah.removeListener(_onActiveAyahChanged);
    AppState.instance.mushafModeNotifier.removeListener(_onMushafModeChanged);
    AppState.instance.currentMushafPage.removeListener(_onMushafPageChanged);
    _voiceSearchNotifier.dispose();
    _isAutoScrolling.dispose();
    _surahNotifier.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(TrackingScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller) {
      _surahNotifier.value = widget.controller.targetSurah;
    }
    if (widget.isRecording && !oldWidget.isRecording) {
      AppState.instance.dismissBanner();
      final int targetAyah =
          widget.controller.currentMatchedVerse?.verse.ayah ??
              widget.controller.activeAyah.value ??
              1;
      _lastAyah = targetAyah;
    }

    if (widget.isVoiceSearching && !oldWidget.isVoiceSearching) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          DialogService.showVoiceSearch(
            context,
            onStop: widget.onVoiceSearchToggle,
            isLoading: widget.isVoiceSearchLoading,
            asrTextNotifier:
                widget.voiceSearchTextNotifier ?? _voiceSearchNotifier,
            searchResultNotifier: widget.voiceSearchController?.currentResult,
            onSelectCandidate: widget.onSelectVoiceCandidate,
            onHoldChanged: widget.onVoiceSearchHoldChanged,
          );
        }
      });
    } else if (!widget.isVoiceSearching && oldWidget.isVoiceSearching) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).popUntil((route) => route.isFirst);
        }
      });
    }
  }

  void _onControllerUpdate() {
    if (widget.controller.targetSurah != _lastSurah) {
      final newSurah = widget.controller.targetSurah;
      _surahNotifier.value = newSurah;
      void applyUpdate() {
        if (!mounted) return;
        setState(() {
          _lastSurah = newSurah;
          _lastAyah = null;
        });
      }

      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        SchedulerBinding.instance.addPostFrameCallback((_) => applyUpdate());
      } else {
        applyUpdate();
      }
    }
  }

  void _onActiveAyahChanged() {
    if (QuranAudioService.instance.isSingleWordMode) return;

    final active = widget.controller.activeAyah.value;
    if (active != null && active != _lastAyah) {
      _lastAyah = active;
      AppState.instance.saveLastPosition(widget.controller.targetSurah, active);
    }
  }

  void _onMushafModeChanged() {
    _isAutoScrolling.value = false;
    final bool isMushaf = AppState.instance.isMushafMode;
    if (isMushaf) {
      final int currentSurah = widget.controller.targetSurah;
      final int currentAyah =
          widget.controller.activeAyah.value ?? AppState.instance.lastAyah;
      final mappedPage =
          MushafView.getPageForAyah(currentSurah, currentAyah) ??
              MushafView.getPageForAyah(currentSurah, 1);
      if (mappedPage != null) {
        AppState.instance.saveMushafPage(mappedPage);
      }
    } else {
      final int targetSurah = _effectiveSurah;
      if (widget.controller.targetSurah != targetSurah) {
        widget.controller.setTargetSurah(
          targetSurah,
          preserveOtherSurahStates: true,
          clearTargetSurah: false,
        );
      }
    }
    _surahNotifier.value = _effectiveSurah;
  }

  void _onMushafPageChanged() {
    if (AppState.instance.isMushafMode) {
      final newSurah = _effectiveSurah;
      if (_surahNotifier.value != newSurah) {
        _surahNotifier.value = newSurah;
      }
    }
  }

  int get _effectiveSurah {
    if (AppState.instance.isMushafMode) {
      final page = AppState.instance.currentMushafPage.value;
      final activeAyah = widget.controller.activeAyah.value;
      final activeSurah = widget.controller.targetSurah;
      if (activeAyah != null &&
          MushafView.isAyahOnPage(
            pageNumber: page,
            surah: activeSurah,
            ayah: activeAyah,
          )) {
        return activeSurah;
      }
      final dominant = MushafView.getDominantSurahOnPage(page);
      if (dominant != null) {
        return dominant;
      }
      final first = MushafView.getFirstAyahOnPage(page);
      if (first != null) {
        return first.$1;
      }
    }
    return widget.controller.targetSurah;
  }

  void _showSurahPicker() {
    DialogService.showSurahPicker(
      context,
      current: _effectiveSurah,
      controller: widget.controller,
      isRecording: widget.isRecording,
      isVoiceSearching: widget.isVoiceSearching,
      onToggleRecord: widget.onToggleRecord,
      onVoiceSearchToggle: widget.onVoiceSearchToggle,
      onPick: (n, {ayah}) async {
          final bool wasRecording = widget.isRecording;
          QuranAudioService.instance.stop();
          if (wasRecording) {
            _setRecording(false);
          }
          if (Navigator.of(context).canPop()) {
            Navigator.pop(context);
          }
          if (!mounted) return;

          final targetAyah = ayah ?? 1;
          await widget.controller.setTargetSurah(
            n,
            preserveOtherSurahStates: true,
            clearTargetSurah: false,
          );
          widget.controller.setManualAyah(n, targetAyah);
          AppState.instance.saveLastPosition(n, targetAyah);
          final mappedPage =
              MushafView.getPageForAyah(n, targetAyah);
          if (mappedPage != null) {
            AppState.instance.saveMushafPage(mappedPage);
          }
          unawaited(QuranTimingService.instance.ensureSurahLoaded(n));
          unawaited(QuranAudioService.ensureAyahDownloaded(n, 1));

          if (wasRecording && !AppState.instance.isListenMode) {
            _setRecording(true);
          }

          setState(() {
            _lastAyah = null;
          });
        },
    );
  }

  void _goToPage(int page) {
    final targetPage = page.clamp(1, 604);
    AppState.instance.saveMushafPage(targetPage);
    AppState.instance.currentMushafPage.value = targetPage;
    final first = MushafView.getFirstAyahOnPage(targetPage);
    if (first != null) {
      widget.controller.setTargetSurah(
        first.$1,
        preserveOtherSurahStates: true,
        clearTargetSurah: false,
      );
      widget.controller.setManualAyah(first.$1, first.$2);
      AppState.instance.saveLastPosition(first.$1, first.$2);
      unawaited(QuranTimingService.instance.ensureSurahLoaded(first.$1));
    }
    setState(() {
      _lastAyah = null;
    });
  }

  void _showPagePicker() {
    final curPage = AppState.instance.currentMushafPage.value.clamp(1, 604);
    DialogService.showPagePicker(
      context,
      currentPage: curPage,
      onPick: _goToPage,
    );
  }

  void _showJuzPicker() {
    final curPage = AppState.instance.currentMushafPage.value.clamp(1, 604);
    final curJuz = QuranPageUtils.getJuzForPage(curPage);
    DialogService.showJuzPicker(
      context,
      currentJuz: curJuz,
      onPick: _goToPage,
    );
  }

  void _showTafsirDialog() {
    final surah = _effectiveSurah;
    final ayah = widget.controller.activeAyah.value ?? 1;
    final surahName = _getSurahName(surah, true);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: DialogTokens.barrierColor,
      builder: (ctx) {
        final app = AppState.instance;
        final isDark = app.isDarkMode;

        return AppBottomSheet(
          maxHeightFactor: 0.65,
          child: Column(
            children: [
              const AppDragHandle(),
              AppModalHeader(
                title: 'تفسير سورة $surahName (الآية $ayah)',
                onClose: () => Navigator.pop(ctx),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF1B2430) : const Color(0xFFFFF4CB),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isDark ? Colors.white12 : const Color(0xFFE2C988),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'سورة $surahName - الآية $ayah',
                          style: const TextStyle(
                            fontFamily: 'cairo',
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF227E08),
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'يمكنك قراءة وتفسير الآيات ومتابعة التلاوة بالضغط على تلاوة أو استخدام الميكروفون للتحقق من الحفظ الذكي.',
                          style: TextStyle(
                            fontFamily: 'cairo',
                            fontSize: 14.5,
                            height: 1.6,
                            color: isDark ? Colors.white70 : Colors.black87,
                          ),
                          textAlign: TextAlign.right,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _showAboutDialog() async {
    try {
      const launchChannel = MethodChannel('com.recitequran.app/launch_params');
      await launchChannel.invokeMethod('openAbout');
    } catch (_) {
      if (mounted) {
        DialogService.showSettings(context);
      }
    }
  }

  Widget _buildTopBar(ThemeColors c, AppState app, double topSafe) {
    final bool isVisible = _showBars || widget.isRecording;
    final safeLeft = MediaQuery.paddingOf(context).left;
    final safeRight = MediaQuery.paddingOf(context).right;

    return AnimatedPositioned(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
      top: isVisible ? topSafe : -80.0,
      left: safeLeft,
      right: safeRight,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: isVisible ? 1.0 : 0.0,
        child: IgnorePointer(
          ignoring: !isVisible,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                height: 32.0,
                color: const Color(0xFF1D0606),
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: Row(
                    children: [
                      // 1. Search (بحث صوتي)
                      _buildTopBarItem(
                        flex: 12,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: const [
                            Icon(Icons.mic, color: Colors.white, size: 14),
                            SizedBox(width: 2),
                            Text(
                              'بحث',
                              style: TextStyle(
                                fontFamily: 'cairo',
                                fontSize: 12.0,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                        tooltip: 'بحث صوتي',
                        onTap: () {
                          widget.onVoiceSearchToggle();
                        },
                      ),
                      _buildTopBarDivider(),
                      // 2. Warsh (ورش)
                      _buildTopBarItem(
                        flex: 10,
                        label: 'ورش',
                        isSelected: _riwaya == QuranRiwaya.warsh,
                        textColor: _riwaya == QuranRiwaya.warsh
                            ? Colors.white
                            : const Color(0xFFAEA7A7),
                        onTap: _switchToWarsh,
                      ),
                      _buildTopBarDivider(),
                      // 3. Hafs (حفص)
                      _buildTopBarItem(
                        flex: 10,
                        label: 'حفص',
                        isSelected: _riwaya == QuranRiwaya.hafs,
                        textColor: _riwaya == QuranRiwaya.hafs
                            ? Colors.white
                            : const Color(0xFFAEA7A7),
                        onTap: () async {
                          AppState.instance.setRiwaya('hafs');
                          if (_riwaya != QuranRiwaya.hafs) {
                            await _resetSessionPreservingPage();
                            if (mounted) {
                              setState(() {
                                _riwaya = QuranRiwaya.hafs;
                              });
                            }
                          }
                        },
                      ),
                      _buildTopBarDivider(),
                      // 4. Listen (استماع)
                      _buildTopBarItem(
                        flex: 11,
                        label: 'استماع',
                        isSelected: app.isListenMode,
                        bgColor: app.isListenMode
                            ? const Color(0xFF227E08)
                            : Colors.transparent,
                        textColor: app.isListenMode
                            ? Colors.white
                            : const Color(0xFFAEA7A7),
                        onTap: () async {
                          if (!app.isListenMode) {
                            if (widget.isRecording) {
                              _pausedRecordingForListen = true;
                              _setRecording(false);
                            }
                            app.setListenMode(true);
                            _showBars = true;
                            app.showBanner(
                              const AppBannerInfo(
                                id: 'listen_hint',
                                messageAr:
                                    'المس أي كلمة للاستماع إليها (يتطلب إنترنت)',
                                messageEn:
                                    'Tap any word to listen (requires internet)',
                                icon: Icons.volume_up,
                                customDuration: Duration(seconds: 3),
                              ),
                            );
                            if (mounted) setState(() {});
                          } else if (QuranAudioService.instance.isPlaying ||
                              QuranAudioService.instance.isBuffering) {
                            await QuranAudioService.instance.stop();
                            widget.controller.clearAudio();
                            if (mounted) setState(() {});
                          } else {
                            app.showBanner(
                              const AppBannerInfo(
                                id: 'listen_hint',
                                messageAr:
                                    'المس أي كلمة للاستماع إليها (يتطلب إنترنت)',
                                messageEn:
                                    'Tap any word to listen (requires internet)',
                                icon: Icons.volume_up,
                                customDuration: Duration(seconds: 3),
                              ),
                            );
                          }
                        },
                      ),
                      _buildTopBarDivider(),
                      // 5. Reading / Hide words (قراءة / إخفاء الكلمات)
                      _buildTopBarItem(
                        flex: 14,
                        label: (!app.isListenMode && app.isBlurMode)
                            ? 'إخفاء الكلمات'
                            : 'قراءة',
                        bgColor: !app.isListenMode
                            ? const Color(0xFF227E08)
                            : Colors.transparent,
                        isSelected: !app.isListenMode,
                        textColor: !app.isListenMode
                            ? Colors.white
                            : const Color(0xFFAEA7A7),
                        onTap: () async {
                          if (app.isListenMode) {
                            await QuranAudioService.instance.stop();
                            widget.controller.clearAudio();
                            app.setListenMode(false);
                            app.dismissBanner();
                            if (_pausedRecordingForListen ||
                                !widget.isRecording) {
                              _pausedRecordingForListen = false;
                              _setRecording(true);
                            }
                          } else if (widget.isLoadingEngine) {
                            app.showBanner(
                              const AppBannerInfo(
                                id: 'model_loading',
                                messageAr: 'جاري تحميل وتجهيز نموذج التلاوة الذكي...',
                                messageEn: 'Downloading & preparing AI voice model...',
                                icon: Icons.downloading_rounded,
                                customDuration: Duration(seconds: 2),
                              ),
                            );
                          } else if (!widget.isRecording) {
                            _setRecording(true);
                          } else {
                            app.toggleBlurMode();
                            if (app.isBlurMode) {
                              app.showBlurBanner(true);
                            } else {
                              app.dismissBanner();
                            }
                          }
                          if (mounted) setState(() {});
                        },
                      ),
                      _buildTopBarDivider(),
                      // 6. Menu (القائمة)
                      _buildTopBarItem(
                        flex: 11,
                        label: 'القائمة',
                        textColor: Colors.white,
                        onTap: () {
                          setState(() {
                            _showAboutBtn = !_showAboutBtn;
                          });
                        },
                      ),
                    ],
                  ),
                ),
              ),
              if (_showAboutBtn)
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Row(
                    children: [
                      const Spacer(flex: 57),
                      const SizedBox(width: 4.0),
                      Expanded(
                        flex: 11,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 1.0),
                          child: InkWell(
                            onTap: () {
                              setState(() {
                                _showAboutBtn = false;
                              });
                              _showAboutDialog();
                            },
                            child: Container(
                              height: 30.0,
                              color: const Color(0xFF1D0606),
                              alignment: Alignment.center,
                              child: const Text(
                                'حول',
                                style: TextStyle(
                                  fontFamily: 'cairo',
                                  fontSize: 12.0,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBarItem({
    required int flex,
    String? label,
    Widget? child,
    bool isSelected = false,
    Color? bgColor,
    Color? textColor,
    required VoidCallback onTap,
    String? tooltip,
  }) {
    return Expanded(
      flex: flex,
      child: Tooltip(
        message: tooltip ?? label ?? '',
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: double.infinity,
            color: bgColor ?? Colors.transparent,
            alignment: Alignment.center,
            child: child ??
                Text(
                  label ?? '',
                  style: TextStyle(
                    fontFamily: 'cairo',
                    fontSize: 12.0,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                    color: textColor ?? (isSelected ? Colors.white : const Color(0xFFAEA7A7)),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBar(ThemeColors c, AppState app, double bottomSafe) {
    final bool isVisible = _showBars || widget.isRecording;
    final safeLeft = MediaQuery.paddingOf(context).left;
    final safeRight = MediaQuery.paddingOf(context).right;

    return AnimatedPositioned(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
      bottom: (!app.isMushafMode && _isAutoScrolling.value)
          ? -90.0 - bottomSafe
          : (isVisible ? bottomSafe : -90.0 - bottomSafe),
      left: safeLeft,
      right: safeRight,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: (!app.isMushafMode && _isAutoScrolling.value)
            ? 0.0
            : (isVisible ? 1.0 : 0.0),
        child: IgnorePointer(
          ignoring: (!app.isMushafMode && _isAutoScrolling.value) || !isVisible,
          child: AnimatedBuilder(
            animation: _bottomBarListenable,
            builder: (context, _) {
              final effectiveSurah = _effectiveSurah;
              final surahName =
                  _getSurahName(effectiveSurah, app.isArabic);
              final currentPage =
                  app.currentMushafPage.value.clamp(1, 604);
              final currentJuz =
                  QuranPageUtils.getJuzForPage(currentPage);

              return Container(
                height: 32.0,
                color: const Color(0xFF1D0606),
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: Row(
                    children: [
                      // 1. Sora (btnS)
                      _buildBottomBarItem(
                        flex: 2,
                        label: surahName,
                        onTap: _showSurahPicker,
                      ),
                      _buildTopBarDivider(),
                      // 2. Microphone button (btnMic)
                      _buildBottomBarItem(
                        flex: 1,
                        child: Container(
                          color: widget.isRecording
                              ? const Color(0xFFB71C1C)
                              : Colors.transparent,
                          alignment: Alignment.center,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                widget.isRecording ? Icons.mic : Icons.mic_none,
                                color: widget.isRecording
                                    ? Colors.white
                                    : const Color(0xFF4CAF50),
                                size: 16,
                              ),
                              const SizedBox(width: 2),
                              Text(
                                widget.isRecording ? 'إيقاف' : 'تلاوة',
                                style: const TextStyle(
                                  fontFamily: 'cairo',
                                  fontSize: 11.5,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                        onTap: () async {
                          if (app.isListenMode) {
                            await QuranAudioService.instance.stop();
                            widget.controller.clearAudio();
                            app.setListenMode(false);
                            app.dismissBanner();
                          }
                          widget.onToggleRecord();
                        },
                      ),
                      _buildTopBarDivider(),
                      // 3. Page (btnP)
                      _buildBottomBarItem(
                        flex: 1,
                        label: '$currentPage',
                        onTap: _showPagePicker,
                      ),
                      _buildTopBarDivider(),
                      // 4. Jouz (btnJ)
                      _buildBottomBarItem(
                        flex: 3,
                        label: 'الجزء $currentJuz',
                        onTap: _showJuzPicker,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBarItem({
    required int flex,
    String? label,
    Widget? child,
    required VoidCallback onTap,
  }) {
    return Expanded(
      flex: flex,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: double.infinity,
          alignment: Alignment.center,
          child: child ??
              Text(
                label ?? '',
                style: const TextStyle(
                  fontFamily: 'cairo',
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: Colors.white,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
        ),
      ),
    );
  }

  Widget _buildTopBarDivider() {
    return Container(
      width: 0.8,
      height: 18.0,
      color: Colors.white.withValues(alpha: 0.15),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final top = MediaQuery.paddingOf(context).top;
    final safeLeft = MediaQuery.paddingOf(context).left;
    final double pageLabelLeft = safeLeft + 16.0;
    final app = AppState.instance;

    return ListenableBuilder(
      listenable: _screenThemeLanguageListenable,
      builder: (context, child) {
        final c = app.colors;

        return Directionality(
          textDirection: app.isArabic ? TextDirection.rtl : TextDirection.ltr,
          child: PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, result) async {
              if (didPop) return;
              AppState.instance.dismissBanner();
              await QuranAudioService.instance.stop();
              AppState.instance.setListenMode(false);
              try {
                const launchChannel = MethodChannel('com.recitequran.app/launch_params');
                await launchChannel.invokeMethod('exitRecitation', {
                  'page': AppState.instance.currentMushafPage.value,
                });
              } catch (_) {
                SystemNavigator.pop();
              }
            },
            child: Scaffold(
            resizeToAvoidBottomInset: false,
            backgroundColor: c.bg,
            body: ValueListenableBuilder<bool>(
              valueListenable: _isAutoScrolling,
              child: Positioned.fill(child: _buildVerseContent(c, app)),
              builder: (context, isAutoScrolling, verseContentChild) {
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    // Main Verse Content (Mushaf View or Verse List View - preserved across auto-scroll toggles)
                    if (verseContentChild != null) verseContentChild,

                    // Top Action Bar (Search | Warsh | Hafs | Listen | Reading | Menu)
                    _buildTopBar(c, app, top),

                    // Bottom Action Bar (Exact QIqra Bar: Sora | Return | Page | Jouz)
                    _buildBottomBar(c, app, bottom),

                    // AI Model Download Progress Overlay
                    ValueListenableBuilder<ModelDownloadProgress>(
                      valueListenable: app.modelDownloadNotifier,
                      builder: (context, dl, _) =>
                          _buildModelDownloadOverlay(c, app, bottom, dl),
                    ),

                    // Modern Floating Slide-Up Banner (Scoped listener prevents full screen rebuilds)
                    ValueListenableBuilder<AppBannerInfo?>(
                      valueListenable: app.bannerNotifier,
                      builder: (context, activeBanner, _) =>
                          _buildModernBottomBanner(c, app, bottom, activeBanner),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
    },
  );
}

  Widget _buildModelDownloadOverlay(
      ThemeColors c, AppState app, double bottom, ModelDownloadProgress dl) {
    final bool visible = dl.isDownloading || widget.isLoadingEngine;
    if (!visible) return const SizedBox.shrink();

    final bool isDark = app.isDarkMode;
    final int pct = (dl.progress * 100).round().clamp(0, 100);
    final String subtitle = dl.isDownloading
        ? '$pct%'
        : 'جاري تهيئة محرك الذكاء الاصطناعي...';

    return Positioned(
      bottom: bottom + 48,
      left: 20,
      right: 20,
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: isDark ? c.surfaceHigh : c.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: c.primary.withValues(alpha: 0.4),
              width: 1.1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.12),
                blurRadius: 16,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.downloading_rounded, color: c.primary, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'تحميل نموذج القراءة بالذكاء الاصطناعي',
                      style: TextStyle(
                        fontFamily: 'cairo',
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: c.text,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: dl.isDownloading ? dl.progress.clamp(0.0, 1.0) : null,
                  minHeight: 6,
                  backgroundColor: c.primary.withValues(alpha: 0.15),
                  valueColor: AlwaysStoppedAnimation<Color>(c.primary),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                subtitle,
                textDirection: TextDirection.ltr,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'cairo',
                  fontSize: 11.5,
                  color: c.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _getSurahName(int surahNum, bool isArabic) {
    final metadata = widget.controller.repository.surahMetadata;
    if (surahNum >= 1 && surahNum <= metadata.length) {
      final s = metadata[surahNum - 1];
      return isArabic ? s.surahName : s.surahNameEn;
    }
    final verse1 = widget.controller.repository.getVerse(surahNum, 1);
    return isArabic ? (verse1?.surahName ?? '') : (verse1?.surahNameEn ?? '');
  }

  // ──────────────────────────────────────────────────────────────────────────
  // Modern Floating Slide-Up Banner (Slides UP from bottom toolbar for all notices)
  // ──────────────────────────────────────────────────────────────────────────
  Widget _buildModernBottomBanner(
      ThemeColors c, AppState app, double bottom, AppBannerInfo? activeBanner) {
    final bool isDark = app.isDarkMode;
    final bool isAr = app.isArabic;
    final bool isVisible = activeBanner != null;

    if (activeBanner != null) {
      _lastBanner = activeBanner;
    }
    final banner = activeBanner ?? _lastBanner;
    if (banner == null) {
      return const SizedBox.shrink();
    }

    final Color accentColor;
    if (banner.customColor != null) {
      accentColor = banner.customColor!(c, isDark);
    } else if (banner.isWarning) {
      accentColor = isDark ? const Color(0xFFF59E0B) : const Color(0xFFD97706);
    } else {
      accentColor = c.primary;
    }

    final Color iconColor =
        (banner.isWarning && isDark) ? const Color(0xFFFBBF24) : accentColor;
    final String message = isAr ? banner.messageAr : banner.messageEn;

    return AnimatedPositioned(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      bottom: isVisible ? (bottom + 42) : (bottom + 16),
      left: 16,
      right: 16,
      child: IgnorePointer(
        ignoring: !isVisible,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 240),
          opacity: isVisible ? 1.0 : 0.0,
          child: RepaintBoundary(
            child: Center(
              child: GestureDetector(
                onTap: () {
                  app.dismissBanner();
                },
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 460),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: isDark ? c.surfaceHigh : c.surface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: accentColor.withValues(alpha: isDark ? 0.38 : 0.30),
                      width: 1.1,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color:
                            Colors.black.withValues(alpha: isDark ? 0.35 : 0.08),
                        blurRadius: 14,
                        offset: const Offset(0, -3),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color:
                              accentColor.withValues(alpha: isDark ? 0.20 : 0.12),
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(
                            color: accentColor.withValues(
                                alpha: isDark ? 0.42 : 0.32),
                            width: 0.8,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          banner.icon,
                          color: iconColor,
                          size: 16,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          message,
                          style: TextStyle(
                            color: c.text,
                            height: 1.35,
                            fontWeight: FontWeight.w600,
                            fontSize: 12.5,
                          ),
                          textAlign: isAr ? TextAlign.right : TextAlign.left,
                          textDirection:
                              isAr ? TextDirection.rtl : TextDirection.ltr,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _resetSessionPreservingPage() async {
    final savedPage = AppState.instance.currentMushafPage.value.clamp(1, 604);
    await QuranAudioService.instance.stop();
    widget.controller.clearAudio();
    AppState.instance.setListenMode(false);
    if (AppState.instance.isBlurMode) {
      AppState.instance.toggleBlurMode();
    }
    AppState.instance.dismissBanner();
    if (widget.isRecording) {
      widget.onSetRecording?.call(false);
    }
    widget.controller.reset();
    AppState.instance.currentMushafPage.value = savedPage;
    AppState.instance.saveMushafPage(savedPage);
  }

  Future<void> _switchToWarsh() async {
    if (await WarshSvgService.instance.checkReady()) {
      AppState.instance.setRiwaya('warsh');
      if (_riwaya != QuranRiwaya.warsh) {
        await _resetSessionPreservingPage();
      }
      if (mounted) {
        setState(() {
          _riwaya = QuranRiwaya.warsh;
        });
      }
      return;
    }

    if (!mounted) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text(
            'تحميل المصحف الذكي لورش',
            style: TextStyle(fontFamily: 'cairo'),
          ),
          content: const Text(
            'لم يتم تحميل المصحف الذكي برواية ورش بعد. هل تريد تحميله الآن؟',
            style: TextStyle(fontFamily: 'cairo'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء', style: TextStyle(fontFamily: 'cairo')),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('تحميل الآن', style: TextStyle(fontFamily: 'cairo')),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true) {
      await _downloadWarshPack();
    }
  }

  Future<void> _downloadWarshPack() async {
    AppState.instance.setRiwaya('warsh');
    if (_riwaya != QuranRiwaya.warsh) {
      await _resetSessionPreservingPage();
    }
    if (mounted) {
      setState(() {
        _riwaya = QuranRiwaya.warsh;
      });
    }
    try {
      await WarshSvgService.instance.downloadAndInstall();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'تعذّر تحميل المصحف الذكي لورش. يرجى التحقق من الاتصال والمحاولة مجدداً.',
              style: TextStyle(fontFamily: 'cairo'),
            ),
          ),
        );
      }
    }
  }

  Widget _buildVerseContent(ThemeColors c, AppState app) {
    if (app.isMushafMode) {
      if (_riwaya == QuranRiwaya.warsh) {
        return ExternalMushafView(
          key: const ValueKey('external_mushaf_warsh'),
          controller: widget.controller,
          riwaya: QuranRiwaya.warsh,
          isRecording: widget.isRecording,
          showBars: _showBars || widget.isRecording,
          onRequestDownloadWarsh: _downloadWarshPack,
          onPageTap: () {
            setState(() {
              _showBars = !_showBars;
              _showAboutBtn = false;
            });
          },
        );
      }
      return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () {
          setState(() {
            _showBars = !_showBars;
            _showAboutBtn = false;
          });
        },
        child: MushafView(
          key: const ValueKey('mushaf_view_main'),
          controller: widget.controller,
          isRecording: widget.isRecording,
          showBars: _showBars || widget.isRecording,
          showBottomPageNumber: true,
        ),
      );
    }

    return RepaintBoundary(
      key: const ValueKey('verse_list_boundary'),
      child: VerseListView(
        key: _verseListKey,
        controller: widget.controller,
        isRecording: widget.isRecording,
        onToggleRecord: widget.onToggleRecord,
        onAutoScrollChanged: (scrolling) {
          _isAutoScrolling.value = scrolling;
        },
      ),
    );
  }
}
