# NS Cloud Drive Release ProGuard / R8 Hardening Rules
-allowaccessmodification

# Strip verbose/debug Android logs from release APKs
-assumenosideeffects class android.util.Log {
    public static boolean isLoggable(java.lang.String, int);
    public static int v(...);
    public static int d(...);
    public static int i(...);
}

# Keep custom NS Cloud Drive native bridges (called by React Native reflection)
-keep class me.naborajs.nsclouddrive.** { *; }

# React Native core, Hermes, JNI & TurboModules
-keep class com.facebook.react.** { *; }
-keep class com.facebook.hermes.** { *; }
-keep class com.facebook.jni.** { *; }
-keep class com.facebook.yoga.** { *; }
-keep class com.facebook.soloader.** { *; }
-keep class com.facebook.fresco.** { *; }

# Expo modules, media, camera, biometrics, images & UI libs
-keep class expo.modules.** { *; }
-keep class com.swmansion.reanimated.** { *; }
-keep class com.swmansion.rnscreens.** { *; }
-keep class com.swmansion.gesturehandler.** { *; }
-keep class com.swmansion.worklets.** { *; }
-keep class com.shopify.flashlist.** { *; }
-keep class com.reactnativekeyboardcontroller.** { *; }
-keep class com.reactnativecommunity.** { *; }
-keep class com.th3rdwave.safeareacontext.** { *; }
-keep class androidx.media3.** { *; }
-keep class com.bumptech.glide.** { *; }
-keep class androidx.biometric.** { *; }
-keep class androidx.camera.** { *; }
-keep class com.google.mlkit.** { *; }
-keep class com.google.zxing.** { *; }

# Suppress optional dependency warnings
-dontwarn okhttp3.**
-dontwarn okio.**
-dontwarn org.conscrypt.**
-dontwarn org.openjsse.**
-dontwarn org.bouncycastle.**
-dontwarn androidx.camera.**
-dontwarn com.google.mlkit.**
