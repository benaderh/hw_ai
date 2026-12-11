/// Tajweed rule categories for acoustic verification (stub for future implementation)
enum TajweedRule {
  maddAsli,       // المد الطبيعي (2 harakat)
  maddMunfasil,   // المد المنفصل (4-5 harakat)
  maddMuttasil,   // المد المتصل (4-5 harakat)
  maddLazim,      // المد اللازم (6 harakat)
  ghunna,         // غنة النون والميم المشددتين (2 harakat)
  qalqalah,       // قلقلة (5 letters: قطب جد)
  ikhfa,          // إخفاء (noon saakinah/tanween before 15 letters)
  idgham,         // إدغام (noon saakinah/tanween before 6 letters)
  izhar,          // إظهار (noon saakinah/tanween before 6 throat letters)
  iqlab,          // إقلاب (noon saakinah/tanween before ba)
  waqf,           // وقوف (proper stopping)
  maddBadl,       // مد بدل (hamza before madd)
  maddAridh,      // مد عارض للسكون
  maddLeen,       // مد لين (ya/waaw saakinah before pause)
}

/// Acoustic thresholds for Tajweed verification (in milliseconds at Tadweer tempo)
/// Tadweer tempo: ~60-80 BPM, 1 harakah ≈ 300-400ms
class TajweedThresholds {
  static const int harakahMs = 350; // Base harakah duration at Tadweer

  // Madd durations (in harakat, converted to ms)
  static const int maddAsliMin = 2 * harakahMs;        // 2 harakat = ~700ms
  static const int maddAsliMax = 3 * harakahMs;        // ~1050ms
  static const int maddMunfasilMin = 4 * harakahMs;    // 4 harakat = ~1400ms
  static const int maddMunfasilMax = 6 * harakahMs;    // ~2100ms
  static const int maddMuttasilMin = 4 * harakahMs;    // 4 harakat = ~1400ms
  static const int maddMuttasilMax = 6 * harakahMs;    // ~2100ms
  static const int maddLazimMin = 6 * harakahMs;       // 6 harakat = ~2100ms
  static const int maddLazimMax = 8 * harakahMs;       // ~2800ms
  static const int ghunnaMin = 2 * harakahMs;          // 2 harakat = ~700ms
  static const int ghunnaMax = 3 * harakahMs;          // ~1050ms
  static const int qalqalahMin = 50;                   // Minimum closure duration
  static const int qalqalahMax = 200;                  // Maximum for light qalqalah

  // Tolerance for acoustic measurement noise
  static const double toleranceFactor = 0.25; // ±25%
}

/// Result of Tajweed acoustic analysis
class TajweedAnalysisResult {
  final TajweedRule rule;
  final bool passed;
  final int expectedMs;
  final int actualMs;
  final double deviationPercent;
  final String? detail;

  TajweedAnalysisResult({
    required this.rule,
    required this.passed,
    required this.expectedMs,
    required this.actualMs,
    required this.deviationPercent,
    this.detail,
  });

  /// Severity: 0 = perfect, 1 = minor, 2 = major, 3 = critical
  int get severity {
    if (passed) return 0;
    if (deviationPercent < 20) return 1;
    if (deviationPercent < 40) return 2;
    return 3;
  }

  Map<String, dynamic> toJson() => {
        'rule': rule.name,
        'passed': passed,
        'expectedMs': expectedMs,
        'actualMs': actualMs,
        'deviationPercent': deviationPercent,
        'severity': severity,
        'detail': detail,
      };
}

/// Tajweed Acoustic Analyzer (stub - to be implemented when recite_quran API stabilizes)
/// Takes phoneme alignments from the ASR engine and verifies Tajweed rules
/// against authentic Tadweer tempo measurements.
class TajweedAnalyzer {
  TajweedAnalyzer._();
  static final TajweedAnalyzer instance = TajweedAnalyzer._();

  /// Analyze a word's phoneme durations for Tajweed rule compliance
  /// Returns empty list for now (stub implementation)
  List<TajweedAnalysisResult> analyzeWord({
    required dynamic verse,
    required int wordIndex,
    required List<dynamic> alignments,
    required Map<String, dynamic> wordContext,
  }) {
    // TODO: Implement when recite_quran exposes PhonemeAlignment and related types
    // This is a stub to avoid compilation errors with current recite_quran v1.0.5
    return [];
  }
}