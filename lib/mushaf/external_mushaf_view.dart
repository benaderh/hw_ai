import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/app_state.dart';
import '../core/highlighting_controller.dart';
import 'quran_image_service.dart';
import 'warsh_svg_service.dart';

/// Full-screen vector SVG reader for the Warsh ('warsh-kfqc') Mushaf with
/// direct on-page ayah polygon highlighting and tap inspection (no top box).
class ExternalMushafView extends StatefulWidget {
  final HighlightingController controller;
  final bool isRecording;
  final bool showBars;
  final VoidCallback? onPageTap;
  final Future<void> Function()? onRequestDownloadWarsh;
  final QuranRiwaya riwaya;

  const ExternalMushafView({
    super.key,
    required this.controller,
    required this.isRecording,
    required this.showBars,
    this.onPageTap,
    this.onRequestDownloadWarsh,
    this.riwaya = QuranRiwaya.warsh,
  });

  @override
  State<ExternalMushafView> createState() => _ExternalMushafViewState();
}

class _ExternalMushafViewState extends State<ExternalMushafView> {
  late PageController _pageController;
  int _currentPage = 1;
  bool _isProgrammaticJump = false;
  int? _lastFollowedSurah;
  int? _lastFollowedAyah;

  @override
  void initState() {
    super.initState();
    final initial = AppState.instance.currentMushafPage.value.clamp(
      1,
      WarshSvgService.totalPages,
    );
    _currentPage = initial;
    _pageController = PageController(initialPage: initial - 1);

    WarshSvgService.instance.checkReady();
    widget.controller.addListener(_onControllerChanged);
    widget.controller.activeAyah.addListener(_onActiveAyahChanged);
    AppState.instance.currentMushafPage.addListener(_onExternalPageChanged);
  }

  @override
  void didUpdateWidget(covariant ExternalMushafView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      oldWidget.controller.activeAyah.removeListener(_onActiveAyahChanged);
      widget.controller.addListener(_onControllerChanged);
      widget.controller.activeAyah.addListener(_onActiveAyahChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    widget.controller.activeAyah.removeListener(_onActiveAyahChanged);
    AppState.instance.currentMushafPage.removeListener(_onExternalPageChanged);
    _pageController.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) {
      _followRecitationCoordinate();
    }
  }

  void _onActiveAyahChanged() {
    if (mounted) {
      _followRecitationCoordinate();
    }
  }

  Future<void> _followRecitationCoordinate() async {
    if (!widget.isRecording) return;
    final (surah, ayah) = widget.controller.recitationCoordinate;
    if (ayah == null || ayah <= 0) return;
    if (surah == _lastFollowedSurah && ayah == _lastFollowedAyah) return;
    _lastFollowedSurah = surah;
    _lastFollowedAyah = ayah;

    final targetPage = await WarshSvgService.instance.getPageForAyah(
      surah,
      ayah,
    );
    if (!mounted || targetPage == null || targetPage == _currentPage) return;
    _jumpToPage(targetPage);
  }

  void _onExternalPageChanged() {
    final target = AppState.instance.currentMushafPage.value.clamp(
      1,
      WarshSvgService.totalPages,
    );
    if (target != _currentPage && _pageController.hasClients) {
      _jumpToPage(target);
    }
  }

  void _jumpToPage(int page) {
    if (!_pageController.hasClients) return;
    _isProgrammaticJump = true;
    _currentPage = page;
    if (AppState.instance.currentMushafPage.value != page) {
      AppState.instance.currentMushafPage.value = page;
    }
    AppState.instance.saveMushafPage(page);
    _pageController
        .animateToPage(
          page - 1,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
          _isProgrammaticJump = false;
        });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = isDark ? Colors.black : const Color(0xFFFFFBF2);

    return ValueListenableBuilder<bool>(
      valueListenable: WarshSvgService.instance.isReadyNotifier,
      builder: (context, ready, _) {
        if (!ready) {
          return _buildNotDownloadedView(context, isDark, bgColor);
        }

        return Container(
          color: bgColor,
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: PageView.builder(
              controller: _pageController,
              itemCount: WarshSvgService.totalPages,
              onPageChanged: (index) {
                final page = index + 1;
                _currentPage = page;
                if (!_isProgrammaticJump &&
                    AppState.instance.currentMushafPage.value != page) {
                  AppState.instance.currentMushafPage.value = page;
                  AppState.instance.saveMushafPage(page);
                }
              },
              itemBuilder: (context, index) {
                final pageNum = index + 1;
                return _WarshVectorPage(
                  pageNumber: pageNum,
                  controller: widget.controller,
                  isDark: isDark,
                  isRecording: widget.isRecording,
                  showBars: widget.showBars,
                  pageBgColor: bgColor,
                  onPageTap: widget.onPageTap,
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _buildNotDownloadedView(
    BuildContext context,
    bool isDark,
    Color bgColor,
  ) {
    final textColor = isDark ? Colors.white : const Color(0xFF1E293B);
    return Container(
      color: bgColor,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: ValueListenableBuilder<double?>(
        valueListenable: WarshSvgService.instance.downloadProgressNotifier,
        builder: (context, progress, _) {
          if (progress != null) {
            final isExtracting = progress < 0;
            final pct = isExtracting ? null : (progress * 100).round();
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 48,
                  height: 48,
                  child: CircularProgressIndicator(
                    value: isExtracting ? null : progress,
                    strokeWidth: 3.5,
                    color: const Color(0xFF0D9488),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  isExtracting
                      ? 'جاري تجهيز صفحات مصحف ورش...'
                      : 'جاري تحميل المصحف الذكي لورش... $pct%',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'cairo',
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: textColor,
                  ),
                ),
              ],
            );
          }

          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.menu_book_rounded,
                size: 56,
                color: textColor.withValues(alpha: 0.7),
              ),
              const SizedBox(height: 16),
              Text(
                'المصحف الذكي برواية ورش غير محمّل بعد',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'cairo',
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: textColor,
                ),
              ),
              const SizedBox(height: 20),
              if (widget.onRequestDownloadWarsh != null)
                ElevatedButton.icon(
                  onPressed: () => widget.onRequestDownloadWarsh!(),
                  icon: const Icon(Icons.download_rounded),
                  label: const Text(
                    'تحميل المصحف الذكي لورش',
                    style: TextStyle(
                      fontFamily: 'cairo',
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0D9488),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _WarshVectorPage extends StatefulWidget {
  final int pageNumber;
  final HighlightingController controller;
  final bool isDark;
  final bool isRecording;
  final bool showBars;
  final Color pageBgColor;
  final VoidCallback? onPageTap;

  const _WarshVectorPage({
    required this.pageNumber,
    required this.controller,
    required this.isDark,
    required this.isRecording,
    required this.showBars,
    required this.pageBgColor,
    this.onPageTap,
  });

  @override
  State<_WarshVectorPage> createState() => _WarshVectorPageState();
}

class _WarshVectorPageState extends State<_WarshVectorPage> {
  static const List<double> _darkInvertMatrix = <double>[
    -1, 0, 0, 0, 255, //
    0, -1, 0, 0, 255, //
    0, 0, -1, 0, 255, //
    0, 0, 0, 1, 0, //
  ];

  WarshPageGeometry? _geometry;
  late Listenable _repaintListenable;

  @override
  void initState() {
    super.initState();
    _repaintListenable = _buildRepaintListenable();
    _loadGeometry();
  }

  Listenable _buildRepaintListenable() => Listenable.merge([
    widget.controller,
    widget.controller.activeAyah,
    AppState.instance.blurModeNotifier,
    AppState.instance.listenModeNotifier,
  ]);

  @override
  void didUpdateWidget(covariant _WarshVectorPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _repaintListenable = _buildRepaintListenable();
    }
    if (oldWidget.pageNumber != widget.pageNumber) {
      _geometry = null;
      _loadGeometry();
    }
  }

  Future<void> _loadGeometry() async {
    final geom = await WarshSvgService.instance.loadPageGeometry(
      widget.pageNumber,
    );
    if (mounted) {
      setState(() {
        _geometry = geom;
      });
    }
  }

  static int _toHafsAyah(int surah, int warshAyah) {
    if (surah == 1) {
      if (warshAyah <= 5) return warshAyah + 1;
      return 7;
    }
    return warshAyah;
  }

  bool _hasAyahError(int surah, int ayah) => false;

  bool _isAyahCompleted(int surah, int ayah) {
    final hafsAyah = _toHafsAyah(surah, ayah);
    return widget.controller.getWordStatus(hafsAyah, 0, surah: surah) == 1 ||
        widget.controller.getWordStatus(hafsAyah, 0, surah: surah) == 2;
  }

  Future<void> _handleTap(Offset localPos, Size renderSize) async {
    final geom = _geometry;
    if (geom == null || renderSize.width <= 0 || renderSize.height <= 0) {
      widget.onPageTap?.call();
      return;
    }

    final vb = geom.viewBox;
    final svgX = vb.left + (localPos.dx / renderSize.width) * vb.width;
    final svgY = vb.top + (localPos.dy / renderSize.height) * vb.height;
    final tapPoint = Offset(svgX, svgY);

    for (final ayah in geom.ayahs) {
      if (_pointInPolygon(tapPoint, ayah.points)) {
        final hafsAyah = _toHafsAyah(ayah.surah, ayah.ayah);
        if (AppState.instance.isListenMode) {
          QuranInteractionService.handleWordTap(
            context: context,
            surah: ayah.surah,
            ayah: hafsAyah,
            wordIndex: 0,
            wordText: '',
            controller: widget.controller,
            isRecording: widget.isRecording,
            onAyahTap: () {
              if (mounted) {
                setState(() {});
              }
            },
          );
          return;
        }

        if (widget.controller.targetSurah != ayah.surah) {
          await widget.controller.setTargetSurah(
            ayah.surah,
            preserveOtherSurahStates: true,
            clearTargetSurah: false,
          );
        }
        widget.controller.setManualAyah(ayah.surah, hafsAyah);
        AppState.instance.saveLastPosition(ayah.surah, hafsAyah);
        if (mounted) {
          setState(() {});
        }
        return;
      }
    }
    widget.onPageTap?.call();
  }

  static bool _pointInPolygon(Offset p, List<Offset> poly) {
    bool inside = false;
    for (int i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      final xi = poly[i].dx;
      final yi = poly[i].dy;
      final xj = poly[j].dx;
      final yj = poly[j].dy;
      final intersect = ((yi > p.dy) != (yj > p.dy)) &&
          (p.dx < (xj - xi) * (p.dy - yi) / ((yj - yi) == 0 ? 1e-9 : (yj - yi)) + xi);
      if (intersect) inside = !inside;
    }
    return inside;
  }

  @override
  Widget build(BuildContext context) {
    final File? svgFile = WarshSvgService.instance.getSvgFile(widget.pageNumber);
    if (svgFile == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final geom = _geometry;
    final viewBox =
        geom?.viewBox ?? const Rect.fromLTWH(-53.8766, -213.6427, 345, 550);
    final aspect = viewBox.width / (viewBox.height == 0 ? 1 : viewBox.height);
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    Widget svgWidget = SvgPicture.file(
      svgFile,
      fit: BoxFit.fill,
    );
    if (widget.isDark) {
      svgWidget = ColorFiltered(
        colorFilter: const ColorFilter.matrix(_darkInvertMatrix),
        child: svgWidget,
      );
    }

    final pageContent = _buildSvgStack(svgWidget, geom);

    final pad = MediaQuery.paddingOf(context);
    const double barHeight = 32.0;
    final double topPad = pad.top + (widget.showBars ? barHeight : 0.0);
    final double bottomPad = pad.bottom + (widget.showBars ? barHeight : 0.0);

    if (isLandscape) {
      return Padding(
        padding: EdgeInsets.only(
          top: topPad,
          bottom: bottomPad,
          left: pad.left,
          right: pad.right,
        ),
        child: SingleChildScrollView(
          child: SizedBox(
            width: double.infinity,
            child: AspectRatio(
              aspectRatio: aspect,
              child: pageContent,
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(
        top: topPad,
        bottom: bottomPad,
        left: pad.left + 10.0,
        right: pad.right + 10.0,
      ),
      child: SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.fill,
          child: SizedBox(
            width: viewBox.width,
            height: viewBox.height,
            child: pageContent,
          ),
        ),
      ),
    );
  }

  Widget _buildSvgStack(Widget svgWidget, WarshPageGeometry? geom) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) => _handleTap(details.localPosition, size),
          child: Stack(
            fit: StackFit.expand,
            children: [
              svgWidget,
              if (geom != null)
                SizedBox.expand(
                  child: CustomPaint(
                    painter: _WarshPolygonPainter(
                      repaint: _repaintListenable,
                      geometry: geom,
                      controller: widget.controller,
                      isDark: widget.isDark,
                      pageBgColor: widget.pageBgColor,
                      hasError: _hasAyahError,
                      isCompleted: _isAyahCompleted,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _WarshPolygonPainter extends CustomPainter {
  final WarshPageGeometry geometry;
  final HighlightingController controller;
  final bool isDark;
  final Color pageBgColor;
  final bool Function(int surah, int ayah) hasError;
  final bool Function(int surah, int ayah) isCompleted;

  _WarshPolygonPainter({
    required Listenable repaint,
    required this.geometry,
    required this.controller,
    required this.isDark,
    required this.pageBgColor,
    required this.hasError,
    required this.isCompleted,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final vb = geometry.viewBox;
    if (vb.width <= 0 || vb.height <= 0) return;

    final (activeSurah, activeAyah) = controller.recitationCoordinate;
    final isBlurEffective =
        AppState.instance.isBlurMode && !AppState.instance.isListenMode;

    final scaleX = size.width / vb.width;
    final scaleY = size.height / vb.height;

    double pageMinX = double.infinity;
    double pageMaxX = -double.infinity;
    for (final a in geometry.ayahs) {
      for (final p in a.points) {
        if (p.dx < pageMinX) pageMinX = p.dx;
        if (p.dx > pageMaxX) pageMaxX = p.dx;
      }
    }

    for (final ayah in geometry.ayahs) {
      final hafsAyah = ayah.surah == 1
          ? (ayah.ayah <= 5 ? ayah.ayah + 1 : 7)
          : ayah.ayah;
      final isActive =
          activeAyah != null &&
          ayah.surah == activeSurah &&
          hafsAyah == activeAyah;
      final err = hasError(ayah.surah, ayah.ayah);
      final done = !isActive && !err && isCompleted(ayah.surah, ayah.ayah);
      final shouldHide = isBlurEffective && !isActive && !err && !done;

      if (!isActive && !err && !done && !shouldHide) continue;

      final rects = _polygonToLineRects(
        ayah.points,
        vb,
        scaleX,
        scaleY,
        pageMinX: pageMinX,
        pageMaxX: pageMaxX,
      );
      if (rects.isEmpty) continue;

      if (shouldHide) {
        final fillPaint = Paint()
          ..color = pageBgColor.withValues(alpha: 0.97)
          ..style = PaintingStyle.fill;
        final borderPaint = Paint()
          ..color = isDark
              ? const Color(0x3394A3B8)
              : const Color(0x3364748B)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8;
        for (final r in rects) {
          final rr = RRect.fromRectAndRadius(r, const Radius.circular(3.0));
          canvas.drawRRect(rr, fillPaint);
          canvas.drawRRect(rr, borderPaint);
        }
        continue;
      }

      final Color fillColor;
      if (err) {
        fillColor = isDark
            ? const Color(0x4DEF4444)
            : const Color(0x38EF4444);
      } else if (isActive) {
        fillColor = isDark
            ? const Color(0x4538BDF8)
            : const Color(0x332563EB);
      } else {
        fillColor = isDark
            ? const Color(0x2834D399)
            : const Color(0x2210B981);
      }

      final fillPaint = Paint()
        ..color = fillColor
        ..style = PaintingStyle.fill;
      final strokePaint = isActive
          ? (Paint()
            ..color = isDark
                ? const Color(0x9938BDF8)
                : const Color(0x772563EB)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2)
          : null;

      for (final r in rects) {
        final rr = RRect.fromRectAndRadius(r, const Radius.circular(3.0));
        canvas.drawRRect(rr, fillPaint);
        if (strokePaint != null) {
          canvas.drawRRect(rr, strokePaint);
        }
      }
    }
  }

  static List<Rect> _polygonToLineRects(
    List<Offset> points,
    Rect vb,
    double scaleX,
    double scaleY, {
    required double pageMinX,
    required double pageMaxX,
  }) {
    if (points.length < 3) return const [];

    final ys = points.map((p) => p.dy).toList()..sort();
    final uniqueYs = <double>[];
    for (final y in ys) {
      if (uniqueYs.isEmpty || (y - uniqueYs.last).abs() > 1.5) {
        uniqueYs.add(y);
      }
    }

    final fullLeft = pageMinX.isFinite ? (pageMinX - vb.left) * scaleX : 0.0;
    final fullRight =
        pageMaxX.isFinite ? (pageMaxX - vb.left) * scaleX : vb.width * scaleX;

    final rects = <Rect>[];
    for (int k = 0; k < uniqueYs.length - 1; k++) {
      final yTop = uniqueYs[k];
      final yBot = uniqueYs[k + 1];
      if (yBot - yTop <= 2.0) continue;
      final yMid = (yTop + yBot) * 0.5;

      final xs = <double>[];
      for (int i = 0; i < points.length; i++) {
        final p1 = points[i];
        final p2 = points[(i + 1) % points.length];
        if ((p1.dy <= yMid && p2.dy > yMid) ||
            (p2.dy <= yMid && p1.dy > yMid)) {
          final xInt =
              p1.dx + (yMid - p1.dy) * (p2.dx - p1.dx) / (p2.dy - p1.dy);
          xs.add(xInt);
        }
      }
      if (xs.length >= 2) {
        rects.add(Rect.fromLTRB(
          fullLeft,
          (yTop - vb.top) * scaleY,
          fullRight,
          (yBot - vb.top) * scaleY,
        ));
      }
    }

    if (rects.isNotEmpty) return rects;

    double minY = points.first.dy;
    double maxY = points.first.dy;
    for (final p in points) {
      if (p.dy < minY) minY = p.dy;
      if (p.dy > maxY) maxY = p.dy;
    }
    return [
      Rect.fromLTRB(
        fullLeft,
        (minY - vb.top) * scaleY,
        fullRight,
        (maxY - vb.top) * scaleY,
      ),
    ];
  }

  @override
  bool shouldRepaint(covariant _WarshPolygonPainter oldDelegate) {
    return oldDelegate.geometry != geometry ||
        oldDelegate.controller != controller ||
        oldDelegate.isDark != isDark ||
        oldDelegate.pageBgColor != pageBgColor;
  }
}
