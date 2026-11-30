import java.net.URI
import java.security.MessageDigest

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}

android {
    namespace = "cz.krechler.bombocut"
    compileSdk = 36

    defaultConfig {
        applicationId = "cz.krechler.bombocut"
        minSdk = 29
        targetSdk = 36
        versionCode = 1
        versionName = "0.1"
        // phones (64 and 32 bit ARM) and the x86_64 emulator; the old 32-bit x86 emulator is left out
        ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a", "x86_64") }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures { compose = true }
    sourceSets {
        // the iOS app's strings (English keys, Czech translations), one source for both apps
        getByName("main") { assets.srcDir(layout.buildDirectory.dir("generated/bombo-assets")) }
    }
    testOptions { unitTests.isReturnDefaultValues = true }
    // fonts are read straight from the package (Typeface.Builder on the asset)
    androidResources { noCompress += listOf("ttf", "otf", "tflite") }
}

kotlin {
    jvmToolchain(17)
}

/**
 * Copies Bombocut/Localizable.xcstrings from the iOS app into the assets (read by `loc`), the Apple Log filter
 * LUTs (the .cube files in Bombocut/Resources, into assets/luts) and the fonts with their licenses (Bombocut/Fonts,
 * into assets/fonts), one source for both apps.
 */
val copyStrings by tasks.registering(Copy::class) {
    from(rootProject.file("../Bombocut/Localizable.xcstrings"))
    from(rootProject.file("../Bombocut/Resources")) { include("*.cube"); into("luts") }
    from(rootProject.file("../Bombocut/Fonts")) { include("*.ttf", "*.otf", "*.txt"); into("fonts") }
    into(layout.buildDirectory.dir("generated/bombo-assets"))
}
tasks.named("preBuild") { dependsOn(copyStrings) }

/**
 * sherpa-onnx (speech model runtime for captions, Apache 2.0): the release AAR, fetched once into app/libs (52 MB, not
 * in git) and checked by SHA-256, so CI and Android Studio build against the exact same file.
 */
val sherpaVersion = "2.0.3"
val sherpaSha256 = "4c766e2e74c9d33d595338c21fe3b305c73ba45d47e96a235675c33142a2ec50"
val sherpaAar = file("libs/sherpa-onnx-$sherpaVersion.aar")
fun sha256(f: File): String = MessageDigest.getInstance("SHA-256").let { md ->
    f.inputStream().use { i -> val b = ByteArray(1 shl 20); while (true) { val n = i.read(b); if (n < 0) break; md.update(b, 0, n) } }
    md.digest().joinToString("") { "%02x".format(it) }
}
if (!sherpaAar.exists() || sha256(sherpaAar) != sherpaSha256) {
    sherpaAar.parentFile.mkdirs()
    val tmp = File(sherpaAar.path + ".part")
    URI("https://github.com/k2-fsa/sherpa-onnx/releases/download/v$sherpaVersion/sherpa-onnx-$sherpaVersion.aar")
        .toURL().openStream().use { i -> tmp.outputStream().use { i.copyTo(it) } }
    check(sha256(tmp) == sherpaSha256) { "sherpa-onnx AAR checksum mismatch" }
    tmp.renameTo(sherpaAar)
}

/**
 * Remove noise (Speech): DPDFNet (Ceva, Apache 2.0, from the DeepFilterNet family), the 48 kHz model sherpa-onnx
 * publishes, fetched once into app/libs (10.6 MB, not in git), checked by SHA-256 and bundled in the assets.
 */
val denoiseModel = file("libs/dpdfnet2_48khz_hr.onnx")
val denoiseSha256 = "0b399f8a58dc4d70d8cd97541f5c39869406145193b957d00a03b66070944928"
if (!denoiseModel.exists() || sha256(denoiseModel) != denoiseSha256) {
    denoiseModel.parentFile.mkdirs()
    val tmp = File(denoiseModel.path + ".part")
    URI("https://github.com/k2-fsa/sherpa-onnx/releases/download/speech-enhancement-models/dpdfnet2_48khz_hr.onnx")
        .toURL().openStream().use { i -> tmp.outputStream().use { i.copyTo(it) } }
    check(sha256(tmp) == denoiseSha256) { "DPDFNet model checksum mismatch" }
    tmp.renameTo(denoiseModel)
}
/**
 * Auto Mix's ears: CED tiny (Xiaomi, Apache 2.0), a sound classifier for AudioSet's 527 sounds, in the int8 ONNX form
 * sherpa-onnx publishes. The release archive is fetched once into app/libs (28 MB, not in git), checked by SHA-256;
 * the 6 MB model and its labels go into the assets.
 */
val taggingArchive = file("libs/sherpa-onnx-ced-tiny-audio-tagging-2024-04-19.tar.bz2")
val taggingSha256 = "84baf315b57d61aa69480c4fee878dab54cbc7be3e877db334e65d8b087e23c3"
if (!taggingArchive.exists() || sha256(taggingArchive) != taggingSha256) {
    taggingArchive.parentFile.mkdirs()
    val tmp = File(taggingArchive.path + ".part")
    URI("https://github.com/k2-fsa/sherpa-onnx/releases/download/audio-tagging-models/sherpa-onnx-ced-tiny-audio-tagging-2024-04-19.tar.bz2")
        .toURL().openStream().use { i -> tmp.outputStream().use { i.copyTo(it) } }
    check(sha256(tmp) == taggingSha256) { "CED model checksum mismatch" }
    tmp.renameTo(taggingArchive)
}
/**
 * Subject mask (Mask > People / Main subject): two MediaPipe segmentation models (Google, Apache 2.0), run on the
 * phone with LiteRT (TensorFlow Lite, Apache 2.0, no Google Play services, nothing sent). Fetched once into app/libs
 * (not in git), checked by SHA-256 and bundled in the assets (segment/), uncompressed so they can be mapped.
 */
val segmentModels = listOf(
    Triple("selfie_segmenter.tflite", "https://storage.googleapis.com/mediapipe-models/image_segmenter/selfie_segmenter/float16/1/selfie_segmenter.tflite",
           "191ac9529ae506ee0beefa6b2c945a172dab9d07d1e802a290a4e4038226658b"),
    Triple("deeplab_v3.tflite", "https://storage.googleapis.com/mediapipe-models/image_segmenter/deeplab_v3/float32/1/deeplab_v3.tflite",
           "ff36e24d40547fe9e645e2f4e8745d1876d6e38b332d39a82f0bf0f5d1d561b3"),
).map { (name, url, sum) ->
    val f = file("libs/$name")
    if (!f.exists() || sha256(f) != sum) {
        f.parentFile.mkdirs()
        val tmp = File(f.path + ".part")
        URI(url).toURL().openStream().use { i -> tmp.outputStream().use { i.copyTo(it) } }
        check(sha256(tmp) == sum) { "$name checksum mismatch" }
        tmp.renameTo(f)
    }
    f
}
tasks.named<Copy>("copyStrings") {
    from(denoiseModel) { into("denoise") }
    from(segmentModels) { into("segment") }
    from(tarTree(resources.bzip2(taggingArchive))) {
        include("**/model.int8.onnx", "**/class_labels_indices.csv")
        eachFile { path = "tagging/" + (if (name.endsWith(".csv")) "labels.csv" else name) }
        includeEmptyDirs = false
    }
}

dependencies {
    implementation(files(sherpaAar))
    // LiteRT (TensorFlow Lite) for the subject mask models, Apache 2.0, standalone (no Play services)
    implementation("com.google.ai.edge.litert:litert:1.0.1")
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.foundation)
    implementation(libs.compose.material3)
    implementation(libs.compose.tooling.preview)
    implementation("androidx.compose.material:material-icons-extended")
    debugImplementation(libs.compose.tooling)
    implementation(libs.activity.compose)
    implementation(libs.lifecycle.viewmodel.compose)
    implementation(libs.media3.exoplayer)
    implementation(libs.media3.transformer)
    implementation(libs.media3.effect)
    implementation(libs.serialization.json)
    implementation(libs.billing)
    testImplementation(libs.junit)
}

// CI log: every unit test with its result (a parity test that skipped for want of fixtures shows as SKIPPED)
tasks.withType<Test>().configureEach {
    testLogging { events("passed", "skipped", "failed") }
}
