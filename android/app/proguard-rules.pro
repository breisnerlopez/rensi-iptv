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
