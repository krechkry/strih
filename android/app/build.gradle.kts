import com.android.build.api.instrumentation.AsmClassVisitorFactory
import com.android.build.api.instrumentation.ClassContext
import com.android.build.api.instrumentation.ClassData
import com.android.build.api.instrumentation.FramesComputationMode
import com.android.build.api.instrumentation.InstrumentationParameters
import com.android.build.api.instrumentation.InstrumentationScope
import org.objectweb.asm.ClassVisitor
import org.objectweb.asm.MethodVisitor
import org.objectweb.asm.Opcodes
import java.util.zip.ZipFile
import java.net.URI
import java.security.MessageDigest
import java.time.ZoneId
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter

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
        versionCode = 1   // the release build has its own, see buildNumber
        versionName = "1.5.2"
        // phones (64 and 32 bit ARM) and the x86_64 emulator; the old 32-bit x86 emulator is left out
        ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a", "x86_64") }
    }

    // Google Play upload key: only on the Mac that has it, never in git (docs/google-play.md, Podpis). Without it (CI)
    // the release build stays unsigned
    val keys = File(System.getProperty("user.home"), ".android-keys/bombocut")
    val uploadKey = File(keys, "upload.jks")
    val uploadPassword = File(keys, "heslo.txt")
    if (uploadKey.exists() && uploadPassword.exists()) signingConfigs {
        create("upload") {
            storeFile = uploadKey
            storePassword = uploadPassword.readText().trim()
            keyAlias = "upload"
            keyPassword = storePassword
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("upload")
            // R8: smaller, and Google Play asks for it. What it must leave alone: proguard-rules.pro. The names it changed
            // are in build/outputs/mapping/release/mapping.txt: keep it with every uploaded build, crashes are unreadable without it
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures { compose = true }
    // the .onnx models stay uncompressed in the APK (read straight from assets)
    androidResources { noCompress += listOf("onnx", "wasm") }
    sourceSets {
        // the iOS app's strings (English keys, Czech translations), one source for both apps
        getByName("main") {
            assets.srcDir(layout.buildDirectory.dir("generated/bombo-assets"))
            // the onnxruntime JNI bridge (see ortJni); the runtime itself comes with sherpa-onnx
            jniLibs.srcDir(layout.buildDirectory.dir("generated/ort-jni"))
        }
    }
    testOptions { unitTests.isReturnDefaultValues = true }
}

kotlin {
    jvmToolchain(17)
    // how the saved types carry what a newer app put in them (model/KeepUnknown.kt)
    compilerOptions { optIn.addAll("kotlinx.serialization.ExperimentalSerializationApi", "kotlinx.serialization.InternalSerializationApi") }
}
// the holder of unknown fields never changes, so the types that have it redraw only when they differ
composeCompiler { stabilityConfigurationFiles.add(layout.projectDirectory.file("stability.conf")) }

/** Puts the calls of engine/Media3Hooks.kt into four spots of Media3 (what for: see there). A spot that isn't found, after
 *  an update of the library, stops the build. */
abstract class Media3Patch : AsmClassVisitorFactory<InstrumentationParameters.None> {
    override fun isInstrumentable(classData: ClassData) = classData.className in classes

    override fun createClassVisitor(classContext: ClassContext, nextClassVisitor: ClassVisitor): ClassVisitor {
        val name = classContext.currentClassData.className
        return object : ClassVisitor(Opcodes.ASM9, nextClassVisitor) {
            var done = 0
            override fun visitMethod(access: Int, method: String, desc: String, signature: String?, exceptions: Array<out String>?): MethodVisitor? {
                val next = super.visitMethod(access, method, desc, signature, exceptions) ?: return null
                return object : MethodVisitor(Opcodes.ASM9, next) {
                    fun hook(what: String, d: String) { super.visitMethodInsn(Opcodes.INVOKESTATIC, "cz/krechler/bombocut/engine/Media3Hooks", what, d, false); done++ }
                    override fun visitCode() {
                        super.visitCode()
                        if (name == EXPORTER && method == "<init>") {
                            super.visitVarInsn(Opcodes.ALOAD, 2)
                            hook("output", "(Landroidx/media3/common/Format;)Landroidx/media3/common/Format;")
                            super.visitVarInsn(Opcodes.ASTORE, 2)
                        }
                    }
                    override fun visitMethodInsn(op: Int, owner: String, m: String, d: String, itf: Boolean) {
                        if (name == SHADER && method == "createWithSampler" && m == "<init>" && owner == SHADER.replace('.', '/')) hook("half", "(Z)Z")
                        super.visitMethodInsn(op, owner, m, d, itf)
                        if (name == ROWS && method == "queueInputTexture" && m == "isTransferHdr") hook("refused", "(Z)Z")
                        if (name == PROCESSOR && method == "checkColors" && m == "isSupportedToneMapping") hook("allowed", "(Z)Z")
                    }
                }
            }
            override fun visitEnd() {
                check(done == 1) { "Media3Patch: $name changed in this version of Media3, $done spots found" }
                super.visitEnd()
            }
        }
    }

    companion object {
        const val EXPORTER = "androidx.media3.transformer.VideoSampleExporter"
        const val ROWS = "androidx.media3.effect.DefaultVideoCompositor"
        const val PROCESSOR = "androidx.media3.effect.DefaultVideoFrameProcessor"
        const val SHADER = "androidx.media3.effect.DefaultShaderProgram"
        val classes = setOf(EXPORTER, ROWS, PROCESSOR, SHADER)
    }
}
/** The number of a build for Google Play: year, month, day and hour in Prague (27010214), so it grows by itself and stays
 *  under Google's limit of 2100000000 until the year 2100. Google takes each number once: a second upload within the hour
 *  needs `-PbuildNumber=`. Only the release build has it: debug builds and CI keep 1, so nothing is built again because an
 *  hour passed. */
val buildNumber: Provider<Int> = providers.gradleProperty("buildNumber").map { it.toInt() }.orElse(provider {
    ZonedDateTime.now(ZoneId.of("Europe/Prague")).format(DateTimeFormatter.ofPattern("yyMMddHH")).toInt()
})
androidComponents {
    onVariants(selector().withBuildType("release")) { v -> v.outputs.forEach { it.versionCode.set(buildNumber) } }
    onVariants { v ->
        v.instrumentation.transformClassesWith(Media3Patch::class.java, InstrumentationScope.ALL) {}
        v.instrumentation.setAsmFramesComputationMode(FramesComputationMode.COPY_FRAMES)
    }
}

/** Copies Bombocut/Localizable.xcstrings from the iOS app into the assets (read by `loc`). */
val copyStrings by tasks.registering(Copy::class) {
    from(rootProject.file("../Bombocut/Localizable.xcstrings"))
    into(layout.buildDirectory.dir("generated/bombo-assets"))
}
/** Copies the iOS app's fonts (Bombocut/Fonts, with their licenses) into assets/fonts: one set of files for both apps. */
val copyFonts by tasks.registering(Copy::class) {
    from(rootProject.file("../Bombocut/Fonts"))
    into(layout.buildDirectory.dir("generated/bombo-assets/fonts"))
}
/** Copies the iPhone's caption translator (Mozilla bergamot-translator, WebAssembly, MPL-2.0) into assets/bergamot. */
val copyBergamot by tasks.registering(Copy::class) {
    from(rootProject.file("../Bombocut/Resources/Bergamot"))
    into(layout.buildDirectory.dir("generated/bombo-assets/bergamot"))
}
/** Copies the iOS app's bundled .cube looks (the Apple Log filters) into assets/luts. */
val copyLuts by tasks.registering(Copy::class) {
    from(rootProject.file("../Bombocut/Resources")) { include("*.cube") }
    into(layout.buildDirectory.dir("generated/bombo-assets/luts"))
}
/** Copies the iOS app's Bombo sticker art (the generated meme shapes and moves, the Absolute Cinema picture) into
 *  assets/stickers: one set of drawings for both apps (Android reads MemeArt.swift's specs, engine/Stickers.kt). */
val copyStickers by tasks.registering(Copy::class) {
    from(rootProject.file("../Bombocut/Editor")) { include("MemeArt.swift") }
    from(rootProject.file("../Bombocut/Resources")) { include("sticker-cinema.png") }
    into(layout.buildDirectory.dir("generated/bombo-assets/stickers"))
}
/** The dancing stickers (iOS 1.5 06): the green guy dancing at 132 BPM, animated PNGs, into assets/stickers/dance. */
val copyDances by tasks.registering(Copy::class) {
    from(rootProject.file("../Bombocut/Resources/BomboDance")) { include("*.apng") }
    into(layout.buildDirectory.dir("generated/bombo-assets/stickers/dance"))
}
/** Copies the iOS app's end card (Resources/EndCard.mp4, 1 s, the green guy, "Made with BOMBOCUT") into assets/endcard. */
val copyEndCard by tasks.registering(Copy::class) {
    from(rootProject.file("../Bombocut/Resources")) { include("EndCard.mp4") }
    into(layout.buildDirectory.dir("generated/bombo-assets/endcard"))
}
/** Copies what Bombo knows (Helper/Knowledge.json, the iPhone app's own help file) into assets/helper: one source for both. */
val copyKnowledge by tasks.registering(Copy::class) {
    from(rootProject.file("../Bombocut/Helper")) { include("Knowledge.json") }
    into(layout.buildDirectory.dir("generated/bombo-assets/helper"))
}
/** Copies the Bombo Library starter set (BomboLibrary/: manifest + CC0 / public domain sounds, 5 MB) into assets. */
val copyLibrary by tasks.registering(Copy::class) {
    from(rootProject.file("../BomboLibrary"))
    into(layout.buildDirectory.dir("generated/bombo-assets/BomboLibrary"))
}
/**
 * Speech cleanup (Speech > Remove noise): GTCRN, a 0.5 MB offline noise removal model (MIT), from sherpa-onnx's own
 * release. Fetched once into app/libs (not in git), checked by SHA-256, copied into assets/speech. Nothing is
 * downloaded by the app itself.
 */
val gtcrnSha256 = "e77603ac0c23dac3227dd2d7135b3a585cbee2679048aecfa886657d3ae1b534"
val gtcrnFile = file("libs/gtcrn_simple.onnx")
val copyDenoiser by tasks.registering(Copy::class) {
    from(gtcrnFile)
    into(layout.buildDirectory.dir("generated/bombo-assets/speech"))
}
/**
 * Subject mask (Mask > People / Main subject): two small offline models, fetched once into app/libs (not in git),
 * checked by SHA-256 and copied into assets/matting. People: Robust Video Matting, MobileNetV3 (GPL-3.0, 15 MB,
 * from its authors' release). Main subject: U2-Net-p (Apache-2.0, 4.6 MB, from rembg's release). Custom (painted
 * objects): EfficientSAM-Ti (Apache-2.0, 41 MB, encoder + point decoder from the authors' Hugging Face repo).
 */
val mattingModels = listOf(
    Triple("rvm_mobilenetv3_fp32.onnx", "https://github.com/PeterL1n/RobustVideoMatting/releases/download/v1.0.0/rvm_mobilenetv3_fp32.onnx",
           "88d4531297118f595bf2fd60f6f566aec2e559393802d1f436c380f0cbbd2828"),
    Triple("u2netp.onnx", "https://github.com/danielgatis/rembg/releases/download/v0.0.0/u2netp.onnx",
           "309c8469258dda742793dce0ebea8e6dd393174f89934733ecc8b14c76f4ddd8"),
    // Custom (painted objects): EfficientSAM-Ti (Apache-2.0, Meta), the authors' ONNX export, image encoder (24.8 MB)
    // and the point decoder (16.6 MB), pinned to one revision of the model repo
    Triple("efficientsam_ti_encoder.onnx", "https://huggingface.co/yunyangx/EfficientSAM/resolve/1cf49585c39567bfc49e991ab8eb31f491ad4877/efficientsam_ti_encoder.onnx",
           "84ed466ffcc5c1f8d08409bc34a23bb364ab2c15e402cb12d4335a42be0e0951"),
    Triple("efficientsam_ti_decoder.onnx", "https://huggingface.co/yunyangx/EfficientSAM/resolve/1cf49585c39567bfc49e991ab8eb31f491ad4877/efficientsam_ti_decoder.onnx",
           "a62f8fa5ea080447c0689418d69e58f1e83e0b7adf9c142e2bd9bcc8045c0b11"),
)
val copyMatting by tasks.registering(Copy::class) {
    from(mattingModels.map { file("libs/${it.first}") })
    into(layout.buildDirectory.dir("generated/bombo-assets/matting"))
}
tasks.named("preBuild") { dependsOn(copyStrings, copyKnowledge, copyFonts, copyLuts, copyEndCard, copyStickers, copyDances, copyLibrary, copyDenoiser, copyMatting, ortJni, copyBergamot) }

/**
 * sherpa-onnx (speech model runtime for captions, Apache 2.0): the release AAR, fetched once into app/libs (52 MB, not
 * in git) and checked by SHA-256, so CI and Android Studio build against the exact same file.
 */
val sherpaVersion = "2.0.3"
val sherpaSha256 = "4c766e2e74c9d33d595338c21fe3b305c73ba45d47e96a235675c33142a2ec50"
val sherpaAar = file("libs/sherpa-onnx-$sherpaVersion.aar")
/** Downloads `url` to `tmp`, trying again twice (Maven Central or GitHub can drop a connection on CI). */
fun download(url: String, tmp: File) {
    var last: Exception? = null
    repeat(3) { attempt ->
        try {
            URI(url).toURL().openStream().use { i -> tmp.outputStream().use { i.copyTo(it) } }
            return
        } catch (e: Exception) {
            last = e
            Thread.sleep(3000L * (attempt + 1))
        }
    }
    throw last!!
}
fun sha256(f: File): String = MessageDigest.getInstance("SHA-256").let { md ->
    f.inputStream().use { i -> val b = ByteArray(1 shl 20); while (true) { val n = i.read(b); if (n < 0) break; md.update(b, 0, n) } }
    md.digest().joinToString("") { "%02x".format(it) }
}
if (!sherpaAar.exists() || sha256(sherpaAar) != sherpaSha256) {
    sherpaAar.parentFile.mkdirs()
    val tmp = File(sherpaAar.path + ".part")
    download("https://github.com/k2-fsa/sherpa-onnx/releases/download/v$sherpaVersion/sherpa-onnx-$sherpaVersion.aar", tmp)
    check(sha256(tmp) == sherpaSha256) { "sherpa-onnx AAR checksum mismatch" }
    tmp.renameTo(sherpaAar)
}

if (!gtcrnFile.exists() || sha256(gtcrnFile) != gtcrnSha256) {
    gtcrnFile.parentFile.mkdirs()
    val tmp = File(gtcrnFile.path + ".part")
    download("https://github.com/k2-fsa/sherpa-onnx/releases/download/speech-enhancement-models/gtcrn_simple.onnx", tmp)
    check(sha256(tmp) == gtcrnSha256) { "GTCRN model checksum mismatch" }
    tmp.renameTo(gtcrnFile)
}

for ((name, url, sum) in mattingModels) {
    val f = file("libs/$name")
    if (!f.exists() || sha256(f) != sum) {
        f.parentFile.mkdirs()
        val tmp = File(f.path + ".part")
        download(url, tmp)
        check(sha256(tmp) == sum) { "$name checksum mismatch" }
        tmp.renameTo(f)
    }
}

/**
 * ONNX Runtime's Java API (Microsoft, MIT) for the mask models. sherpa-onnx already ships the runtime itself
 * (libonnxruntime.so 1.28.2) and two copies cannot sit in one app, so only the Java classes and the small JNI
 * bridge come from Microsoft's 1.28.0 AAR (Maven Central, SHA-256 checked). The bridge asks for the runtime's
 * 1.28.0 symbol version; the same C API is in 1.28.2, so that one name (and its ELF hash) is changed to 1.28.2.
 * The result is checked against known SHA-256 sums, so every build gets the exact same bytes.
 */
val ortVersion = "1.28.0"
val ortSha256 = "f351a0638696f54b35184290dbc001d66daae17281ad0b548d2c70347d53b8a9"
val ortAar = file("libs/onnxruntime-android-$ortVersion.aar")
if (!ortAar.exists() || sha256(ortAar) != ortSha256) {
    ortAar.parentFile.mkdirs()
    val tmp = File(ortAar.path + ".part")
    download("https://repo1.maven.org/maven2/com/microsoft/onnxruntime/onnxruntime-android/$ortVersion/onnxruntime-android-$ortVersion.aar", tmp)
    check(sha256(tmp) == ortSha256) { "onnxruntime AAR checksum mismatch" }
    tmp.renameTo(ortAar)
}
val ortJar = file("libs/onnxruntime-$ortVersion-classes.jar")
val ortJniSums = mapOf(
    "arm64-v8a" to "784122ee634945519cadf68a1a84ed27110ea09900efc2eb1bc6b28bdc69a1c7",
    "armeabi-v7a" to "7775ecd96f050d371c0d333996dd8eb9b6fb5101513229ab18bb59a941af325b",
    "x86_64" to "49e453467ad4074fb88a4a92f459933aa3491938ebac961b564fe8aa3ccec831",
)
val ortJniDir = layout.buildDirectory.dir("generated/ort-jni").get().asFile
fun elfHash(s: String): Long {
    var h = 0L
    for (c in s) { h = ((h shl 4) + c.code) and 0xffffffffL; val g = h and 0xf0000000L; if (g != 0L) h = h xor (g ushr 24); h = h and g.inv() and 0xffffffffL }
    return h
}
fun replaceOnce(b: ByteArray, from: ByteArray, to: ByteArray) {
    val hits = (0..b.size - from.size).filter { i -> from.indices.all { b[i + it] == from[it] } }
    check(hits.size == 1) { "onnxruntime JNI patch: ${hits.size} matches" }
    to.copyInto(b, hits[0])
}
fun le32(v: Long) = ByteArray(4) { ((v ushr (8 * it)) and 0xff).toByte() }
val ortJni by tasks.registering {
    inputs.file(ortAar)
    outputs.dir(ortJniDir)
    outputs.file(ortJar)
    doLast {
        ZipFile(ortAar).use { z ->
            z.getInputStream(z.getEntry("classes.jar")).use { i -> ortJar.outputStream().use { i.copyTo(it) } }
            for ((abi, sum) in ortJniSums) {
                val b = z.getInputStream(z.getEntry("jni/$abi/libonnxruntime4j_jni.so")).use { it.readBytes() }
                replaceOnce(b, "VERS_1.28.0".toByteArray(), "VERS_1.28.2".toByteArray())
                replaceOnce(b, le32(elfHash("VERS_1.28.0")), le32(elfHash("VERS_1.28.2")))
                val out = File(ortJniDir, "$abi/libonnxruntime4j_jni.so")
                out.parentFile.mkdirs(); out.writeBytes(b)
                check(sha256(out) == sum) { "patched onnxruntime JNI ($abi) checksum mismatch" }
            }
        }
    }
}
// the classes jar has to exist before Gradle resolves the compile classpath
if (!ortJar.exists()) ZipFile(ortAar).use { z -> z.getInputStream(z.getEntry("classes.jar")).use { i -> ortJar.outputStream().use { i.copyTo(it) } } }

dependencies {
    implementation(files(sherpaAar))
    implementation(files(ortJar))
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
    constraints {
        // Play Billing's play-services pull in Fragment 1.1.0, too old for registerForActivityResult: the release check
        // (lintVitalRelease) stops the build on it
        implementation(libs.fragment)
    }
    testImplementation(libs.junit)
}

// CI log: every unit test with its result (a parity test that skipped for want of fixtures shows as SKIPPED)
tasks.withType<Test>().configureEach {
    testLogging { events("passed", "skipped", "failed") }
    // the tests read these straight from the repo: without this line a change only there (new parity fixtures) ran no test at all
    inputs.files(listOf("shared", "BomboLibrary", "Bombocut/Fonts", "Bombocut/Resources", "Bombocut/Localizable.xcstrings", "Bombocut/Helper/Knowledge.json",
        "Bombocut/Editor/CaptionsSheet.swift", "android/app/src/main/assets/strings-android.json").map { rootProject.file("../$it") }).withPropertyName("repoFiles").withPathSensitivity(PathSensitivity.RELATIVE)
}
