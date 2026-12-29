# Flutter / Android release R8 混淆保留规则（§19.3 / §19.4）
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# 保留原生 JNI / sqlite3 / Drift 相关桥接类
-keep class com.github.dart_lang.jni.** { *; }
-keepclassmembers class * {
    native <methods>;
}
-dontwarn io.flutter.embedding.**

# Room creates RoomDatabase implementations (including WorkManager's WorkDatabase_Impl)
# by reflection during Android startup; R8 full mode strips no-arg constructors unless kept.
-keep class * extends androidx.room.RoomDatabase {
    <init>();
}
