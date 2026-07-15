# Schützt die ZXing-Bibliothek vor der Code-Optimierung
-keep class com.google.zxing.** { *; }
-keep class id.flutter.flutter_background_service.** { *; }

# Falls du Http-Clients nutzt, die Fehlermeldungen via Reflektion ausgeben
-dontwarn com.google.zxing.**