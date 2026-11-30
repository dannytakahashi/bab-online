# Keep kotlinx.serialization models & generic signatures
-keepattributes *Annotation*, InnerClasses, Signature, Exceptions
-dontnote kotlinx.serialization.AnnotationsKt
-keepclassmembers class kotlinx.serialization.json.** {
    *** Companion;
}
-keepclasseswithmembers class kotlinx.serialization.json.** {
    kotlinx.serialization.KSerializer serializer(...);
}
-keep,includedescriptorclasses class com.babonline.android.**$$serializer { *; }
-keep class com.babonline.android.model.** { *; }
-keepclassmembers class com.babonline.android.** {
    *** Companion;
}
-keepclasseswithmembers class com.babonline.android.** {
    kotlinx.serialization.KSerializer serializer(...);
}

# Keep WebRTC JNI classes
-keep class org.webrtc.** { *; }
-dontwarn org.webrtc.**

# Keep Socket.IO / Engine.IO / OkHttp
-keep class io.socket.** { *; }
-dontwarn io.socket.**
-dontwarn okhttp3.**
-dontwarn okio.**
