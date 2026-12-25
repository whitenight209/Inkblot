-keep class com.sun.jna.** { *; }
-keep class uniffi.inkcore.** { *; }
# JNA's optional AWT bridge is unreachable on Android.
-dontwarn java.awt.Component
-dontwarn java.awt.GraphicsEnvironment
-dontwarn java.awt.HeadlessException
-dontwarn java.awt.Window
