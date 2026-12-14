# HealthHome release build: keep classes that are used through reflection
# by plugins, so code shrinking (R8) does not break them.

# Razorpay checkout
-keepattributes *Annotation*
-dontwarn com.razorpay.**
-keep class com.razorpay.** { *; }
-optimizations !method/inlining/
-keepclasseswithmembers class * {
  public void onPayment*(...);
}

# Agora video calls
-keep class io.agora.** { *; }
-dontwarn io.agora.**

# Firebase / Google sign-in / Play services
-keep class com.google.firebase.** { *; }
-keep class com.google.android.gms.** { *; }
-dontwarn com.google.android.gms.**

# Local notifications (scheduled/notification payload classes use Gson)
-keep class com.dexterous.** { *; }
-keepattributes Signature
-keep class com.google.gson.** { *; }

# Syncfusion PDF viewer
-dontwarn com.syncfusion.**

# Kotlin and Play Core (deferred components referenced by Flutter)
-dontwarn kotlinx.**
-dontwarn com.google.android.play.core.**
