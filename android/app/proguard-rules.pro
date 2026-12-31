# Add project-specific ProGuard rules here when needed.

# VideoImages.kt lee estos campos por reflexión para devolver al decodificador
# las imágenes que Flutter retiene.
-keepclassmembers class io.flutter.embedding.engine.renderer.FlutterRenderer {
    *** imageReaderProducers;
}
-keepclassmembers class io.flutter.embedding.engine.renderer.FlutterRenderer$ImageReaderSurfaceProducer {
    *** lock;
    *** lastDequeuedImage;
    *** imageReaderQueue;
}
-keepclassmembers class io.flutter.embedding.engine.renderer.FlutterRenderer$ImageReaderSurfaceProducer$PerImage {
    *** image;
}
-keepclassmembers class io.flutter.embedding.engine.renderer.FlutterRenderer$ImageReaderSurfaceProducer$PerImageReader {
    *** imageQueue;
}

# --- media_kit -------------------------------------------------------------
# Lo que R8 no ve porque se llama desde fuera de Java. libmpv y Dart buscan el
# ayudante por su nombre completo (JNI, `dlsym`), y es quien le da a ffmpeg la
# máquina virtual para MediaCodec: renombrarlo deja el vídeo sin decodificador
# por hardware, o cierra la app al abrir el primero.
-keep class com.alexmercerind.mediakitandroidhelper.** { *; }
-keep class com.alexmercerind.media_kit_video.** { *; }
-keep class com.alexmercerind.media_kit_libs_android_video.** { *; }
# VideoOutput lee este campo por reflexión.
-keepclassmembers class io.flutter.embedding.engine.FlutterEngine {
    io.flutter.embedding.engine.FlutterJNI flutterJNI;
}

# --- JNI propio (src/main/cpp/rensi_mpv.c) ---------------------------------
# Las funciones se enlazan por nombre: Java_info_breisner_…_MpvNativo_*.
-keep class info.breisner.rensi.iptv.videoplane.MpvNativo { *; }

# Cualquier otra clase con métodos nativos conserva su nombre y el de ellos.
-keepclasseswithmembernames,includedescriptorclasses class * {
    native <methods>;
}

# --- flutter_local_notifications -------------------------------------------
# Guarda los avisos programados como JSON con Gson, que lee tipos genéricos y
# nombres de campo: sin esto los recordatorios se pierden al reiniciar.
-keepattributes Signature,*Annotation*
-keep class com.dexterous.flutterlocalnotifications.models.** { *; }
-keep class * extends com.google.gson.reflect.TypeToken
-keepclassmembers,allowobfuscation class * {
    @com.google.gson.annotations.SerializedName <fields>;
}
