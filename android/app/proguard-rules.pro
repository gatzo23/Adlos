# Schützt die ZXing-Bibliothek vor der Code-Optimierung
-keep class com.google.zxing.** { *; }
-keep class id.flutter.flutter_background_service.** { *; }

# flutter_local_notifications & Gson support (prevents 'Missing type parameter' crash)
-keep class com.dexterous.flutterlocalnotifications.** { *; }
-keep class com.google.gson.** { *; }
-keepclassmembers class * extends com.google.gson.TypeAdapter {
    <init>(...);
}
-keepattributes Signature
-keepattributes *Annotation*
-dontwarn com.dexterous.flutterlocalnotifications.**
-dontwarn com.google.gson.**

# WebRTC native & reflection
-keep class org.webrtc.** { *; }
-dontwarn org.webrtc.**

# Falls du Http-Clients nutzt, die Fehlermeldungen via Reflektion ausgeben
-dontwarn com.google.zxing.**