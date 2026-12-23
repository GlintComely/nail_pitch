# Keep Flutter embedding & plugin JNI entrypoints safe under R8 shrinking.
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class com.llfbandit.record.** { *; }
-keep class xyz.luan.audioplayers.** { *; }
-keep class com.baseflow.permissionhandler.** { *; }
-keep class dev.fluttercommunity.plus.wakelock.** { *; }
-dontwarn java.lang.invoke.**
-dontwarn javax.annotation.**
# Optional Play Store deferred components referenced by Flutter engine (unused here).
-dontwarn com.google.android.play.core.**
