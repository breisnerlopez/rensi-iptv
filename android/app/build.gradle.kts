import java.util.Properties
import java.io.FileInputStream
import java.security.MessageDigest
import java.util.Base64

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Key properties dosyasını yükle
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

// Variante QA (`assembleQa`): app aparte que convive con la real en la misma TV.
// La clave se pasa por entorno o propiedad de Gradle; nunca vive en el repo.
// Sin ella se usa la clave debug por defecto de la máquina. Ver docs/QA.md.
fun qaSetting(property: String, env: String): String? =
    (project.findProperty(property) as String? ?: System.getenv(env))?.takeIf { it.isNotBlank() }

android {
    namespace = "info.breisner.rensi.iptv"
    compileSdk = 36
    ndkVersion = "27.0.12077973"

    compileOptions {
        // Required by flutter_local_notifications (EPG reminders): it uses
        // java.time APIs that must be desugared to run on minSdk 24.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    // Signing configurations
    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                keyAlias = keystoreProperties["keyAlias"] as String?
                keyPassword = keystoreProperties["keyPassword"] as String?
                storeFile = keystoreProperties["storeFile"]?.let { file(it as String) }
                storePassword = keystoreProperties["storePassword"] as String?
            }
        }
        create("qa") {
            val keystore = qaSetting("rensiQaKeystore", "RENSI_QA_KEYSTORE")
            if (keystore != null) {
                storeFile = file(keystore)
                storePassword =
                    qaSetting("rensiQaKeystorePassword", "RENSI_QA_KEYSTORE_PASSWORD") ?: "android"
                keyAlias = qaSetting("rensiQaKeyAlias", "RENSI_QA_KEY_ALIAS") ?: "androiddebugkey"
                keyPassword = qaSetting("rensiQaKeyPassword", "RENSI_QA_KEY_PASSWORD") ?: "android"
            } else {
                initWith(getByName("debug"))
            }
        }
    }

    defaultConfig {
        applicationId = "info.breisner.rensi.iptv"
        minSdk = 24
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["appLabel"] = "Rensi IPTV"
    }

    // Guarda nativa del plano de vídeo (videoplane/): suelta la Surface de mpv.
    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    buildTypes {
        getByName("release") {
            // Sadece keystore dosyası varsa signing kullan
            if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            }
            isMinifyEnabled = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }

        // CI için imzasız build type
        create("releaseUnsigned") {
            isMinifyEnabled = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            // signingConfig tanımlanmıyor - imzasız build
        }

        // App de pruebas: mismo código y optimización que release (AOT, R8),
        // con otro paquete, nombre, icono y firma. Las órdenes de prueba
        // (siembra, reproducción directa) exigen además `RENSI_QA` en Dart.
        create("qa") {
            initWith(getByName("release"))
            proguardFile("proguard-qa.pro")
            matchingFallbacks += "release"
            isDebuggable = false
            signingConfig = signingConfigs.getByName("qa")
            applicationIdSuffix = ".qa"
            versionNameSuffix = "-qa"
            manifestPlaceholders["appLabel"] = "Rensi QA"
            // Comparar motores de dibujo en un aparato: -PrensiQaImpeller=false
            // vuelve a Skia solo en esta variante.
            manifestPlaceholders["qaImpeller"] =
                (project.findProperty("rensiQaImpeller") as String?) ?: "true"
        }
    }
}

// Flutter copia los build types de la app a cada plugin tal cual, y ahí `qa`
// rompería (sufijo de paquete) o los minificaría sueltos. Se adelanta un `qa`
// propio en cada biblioteca; el de Flutter ya no lo pisa. Copia el release tal
// como está al aplicar el plugin: si algún plugin ajustara después el suyo
// (hoy ninguno lo hace), ese ajuste no llegaría a `qa`.
rootProject.subprojects {
    plugins.withId("com.android.library") {
        extensions.configure<com.android.build.api.dsl.LibraryExtension> {
            if (buildTypes.findByName("qa") == null) {
                buildTypes.create("qa") { initWith(buildTypes.getByName("release")) }
            }
        }
    }
}

// Motor propio (tool/motor/), apagado de fábrica. Un solo interruptor:
// --dart-define=RENSI_MOTOR_PROPIO=true cambia también la libmpv de media_kit por la
// compilada allí. RENSI_MOTOR (o -PrensiMotor) dice en qué carpeta está; por defecto
// build/motor/salida. Solo se aceptan los .jar cuya suma está en tool/motor/sumas.txt.
val motorPropio = (project.findProperty("dart-defines") as String?).orEmpty().split(",")
    .filter { it.isNotEmpty() }
    .any { String(Base64.getDecoder().decode(it)) == "RENSI_MOTOR_PROPIO=true" }
val carpetaMotor = qaSetting("rensiMotor", "RENSI_MOTOR")
if (carpetaMotor != null && !motorPropio && project.hasProperty("dart-defines")) {
    throw GradleException(
        "RENSI_MOTOR sin --dart-define=RENSI_MOTOR_PROPIO=true: el APK llevaría la libmpv de serie."
    )
}
if (motorPropio) {
    val salida = carpetaMotor ?: rootProject.file("../build/motor/salida").path
    val sumas = rootProject.file("../tool/motor/sumas.txt").readLines().map { it.trim() }
    rootProject.subprojects {
        if (name != "media_kit_libs_android_video") return@subprojects
        // La receta descarga sus .jar al configurarse; aquí ya están.
        afterEvaluate {
            val destino = layout.buildDirectory.dir("output").get().asFile
            listOf("armeabi-v7a", "arm64-v8a", "x86_64").forEach { abi ->
                val jar = File("$salida/$abi/rensi-$abi.jar")
                if (!jar.exists()) {
                    throw GradleException("Falta $jar: tool/motor/compilar.sh $abi")
                }
                val suma = MessageDigest.getInstance("SHA-256").digest(jar.readBytes())
                    .joinToString("") { "%02x".format(it) }
                if ("$suma  rensi-$abi.jar" !in sumas) {
                    throw GradleException("$jar no es el de tool/motor/sumas.txt ($suma)")
                }
                jar.copyTo(File(destino, "default-$abi.jar"), overwrite = true)
            }
            // No hay motor propio para esta arquitectura: mejor sin ella que mezclada.
            File(destino, "default-x86.jar").delete()
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    // The rules of the TV home screen are tested on the JVM (src/test), where
    // Android's own org.json is only a stub.
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
    // Orden y límites de espera del plano de vídeo: mismos tests JVM (src/test).
    // Backports java.time (and other JDK 8+ APIs) so flutter_local_notifications
    // works on API 24+. Version tracked to the plugin's requirement.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // Android TV / Google TV home screen: preview channels (rows) and the
    // "Watch Next" row. See TvHomePublisher.kt.
    implementation("androidx.tvprovider:tvprovider:1.0.0")

    // --- Dependencias SOLO de la variante QA (sondas, herramientas de prueba).
    // Van aquí con "qaImplementation"("grupo:artefacto:versión"); nunca con
    // `implementation`, que las metería también en la app real.

    // Sonda S3: reproductor de referencia (Media3/ExoPlayer) sobre SurfaceView.
    "qaImplementation"("androidx.media3:media3-exoplayer:1.4.1")
    "qaImplementation"("androidx.media3:media3-exoplayer-hls:1.4.1")
}
