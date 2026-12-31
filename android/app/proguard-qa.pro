# Solo para la variante QA: la sonda S4e lee por reflexión cuántas imágenes retiene
# la textura de Flutter (sondas/ImagenesDeTextura.kt).
-keepclassmembers class io.flutter.embedding.engine.renderer.FlutterRenderer {
    java.util.List imageReaderProducers;
}
-keepclassmembers class io.flutter.embedding.engine.renderer.FlutterRenderer$ImageReaderSurfaceProducer {
    public int numImages();
    public int pendingDequeuedImages();
}
