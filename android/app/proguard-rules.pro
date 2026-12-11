# Flutter wrapper
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.**  { *; }
-keep class io.flutter.util.**  { *; }
-keep class io.flutter.view.**  { *; }
-keep class io.flutter.**  { *; }
-keep class io.flutter.plugins.**  { *; }

# Ignore Flutter's missing Play Core warnings
-dontwarn com.google.android.play.core.**

# Keep Flutter Embedding classes safe
-keep class io.flutter.embedding.** { *; }

# CRITICAL: Keep Sherpa-ONNX C++ JNI bindings safe from being deleted by R8
-keep class com.k2fsa.sherpa.** { *; }

# Flutter WebRTC
-keep class com.cloudwebrtc.webrtc.** { *; }
-keep class org.webrtc.** { *; }
-keep class org.jni_zero.** { *; }
-dontwarn org.jni_zero.JniZeroJni

# Audio & Media plugins
-keep class com.ryanheise.** { *; }
-dontwarn com.ryanheise.**

# CRITICAL: Keep native Quran activities, models, views, and helpers safe from R8 shrinking
-keep class quran.hb.com.quran.** { *; }
-keepclassmembers class quran.hb.com.quran.** { *; }

# Play Asset Delivery (PAD)
-keep class com.recitequran.app.pad.** { *; }
-keepclassmembers class com.recitequran.app.pad.** { *; }
-keep class com.google.android.play.core.assetpacks.** { *; }
-dontwarn com.google.android.play.core.assetpacks.**

# Kotlin Coroutines
-keep class kotlinx.coroutines.** { *; }