import groovy.json.JsonOutput
import groovy.json.JsonSlurper
import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
    alias(libs.plugins.ksp)
    // JVM screenshot rendering of the Compose screens (no emulator needed): ./gradlew :app:recordPaparazziDebug
    alias(libs.plugins.paparazzi)
}

// ---------------------------------------------------------------------------------------
// Signing: same rule as the phone (pushups_tracker/android/app/build.gradle.kts).
// android/key.properties when it exists, else ~/.android/debug.keystore. The Data Layer
// only connects apps with the same applicationId AND the same certificate.
// ---------------------------------------------------------------------------------------
val phoneAndroidDir = rootProject.file("../pushups_tracker/android")
val phoneKeyProperties = Properties().apply {
    val f = File(phoneAndroidDir, "key.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}
val debugKeystore = File(System.getProperty("user.home"), ".android/debug.keystore")

// ---------------------------------------------------------------------------------------
// Voice clips (spec §4, plan F1.4): copy only the Dalia clips this companion can announce
// (couch_to_5k + fixed|complete) from the phone's pack and generate voice_index.json.
// Nothing is committed under wear/: the clips are generated into build/ on every build.
// ---------------------------------------------------------------------------------------
abstract class GenerateVoiceAssets : DefaultTask() {
    @get:InputFile
    @get:PathSensitive(PathSensitivity.RELATIVE)
    abstract val manifestFile: RegularFileProperty

    @get:InputDirectory
    @get:PathSensitive(PathSensitivity.RELATIVE)
    abstract val voiceDir: DirectoryProperty

    @get:Input
    abstract val keyPrefixes: ListProperty<String>

    @get:OutputDirectory
    abstract val outputDir: DirectoryProperty

    @TaskAction
    fun generate() {
        val out = outputDir.get().asFile
        out.deleteRecursively()
        val clipsOut = File(out, "voice/clips").apply { mkdirs() }

        @Suppress("UNCHECKED_CAST")
        val manifest = JsonSlurper().parse(manifestFile.get().asFile) as Map<String, Any?>
        @Suppress("UNCHECKED_CAST")
        val clips = manifest["clips"] as Map<String, String>
        val prefixes = keyPrefixes.get()
        val selected = clips.filterKeys { key -> prefixes.any { key.startsWith(it) } }.toSortedMap()
        if (selected.isEmpty()) throw GradleException("No voice clips matched $prefixes in ${manifestFile.get().asFile}")

        // The phone's Dalia clips are quiet (mean about -19..-21 dBFS). Boost the watch's
        // build-time copies by 3.5 dB with a limiter at -1 dBFS peak, so cues are audible
        // on the speaker and Bluetooth earbuds without clipping. The phone pack is untouched.
        // If ffmpeg is unavailable (or fails on a file), copy the original instead of failing.
        val ffmpeg = System.getenv("FFMPEG")?.takeIf { it.isNotBlank() } ?: "ffmpeg"
        val haveFfmpeg = runCatching {
            val p = ProcessBuilder(ffmpeg, "-version").redirectErrorStream(true).start()
            p.inputStream.bufferedReader().use { it.readText() }
            p.waitFor() == 0
        }.getOrDefault(false)
        if (!haveFfmpeg) logger.warn("ffmpeg not found: voice clips copied without loudness boost")
        var boosted = 0

        val index = linkedMapOf<String, String>()
        val copied = mutableSetOf<String>()
        for ((key, rel) in selected) {
            val src = File(voiceDir.get().asFile, rel)
            if (!src.isFile) throw GradleException("Voice clip for '$key' missing: $src")
            val name = src.name
            val firstCopy = copied.add(name)
            if (firstCopy) {
                val dst = File(clipsOut, name)
                if (haveFfmpeg && src.name.endsWith(".mp3", ignoreCase = true)) {
                    val proc = ProcessBuilder(
                        ffmpeg, "-y", "-hide_banner", "-loglevel", "error",
                        "-i", src.absolutePath,
                        "-af", "volume=3.5dB,alimiter=limit=0.89:attack=5:release=50",
                        "-ar", "44100", "-ac", "1", "-codec:a", "libmp3lame", "-b:a", "96k",
                        dst.absolutePath,
                    ).redirectErrorStream(true).start()
                    val output = proc.inputStream.bufferedReader().readText()
                    val exit = proc.waitFor()
                    if (exit == 0 && dst.isFile && dst.length() > 0L) {
                        boosted++
                    } else {
                        logger.warn("ffmpeg loudness boost failed for $name (exit $exit): ${output.trim()} — copying original")
                        dst.delete()
                        src.copyTo(dst, overwrite = true)
                    }
                } else {
                    src.copyTo(dst, overwrite = true)
                }
            }
            index[key] = "voice/clips/$name"
        }
        val doc = linkedMapOf(
            "schema" to 1,
            "voice" to manifest["voice"],
            "label" to manifest["label"],
            "locale" to manifest["locale"],
            "sourceGeneratedAt" to manifest["generatedAt"],
            "clips" to index,
        )
        File(out, "voice/voice_index.json").writeText(JsonOutput.prettyPrint(JsonOutput.toJson(doc)))
        val bytes = clipsOut.listFiles().orEmpty().sumOf { it.length() }
        logger.lifecycle("Voice assets: ${index.size} keys -> ${copied.size} clips ($bytes bytes); loudness boost: $boosted/${copied.size} via ffmpeg")
    }
}

val phoneVoiceDir = rootProject.file("../pushups_tracker/assets/voice")
val generateVoiceAssets = tasks.register<GenerateVoiceAssets>("generateVoiceAssets") {
    manifestFile.set(File(phoneVoiceDir, "manifest.json"))
    voiceDir.set(phoneVoiceDir)
    keyPrefixes.set(listOf("couch_to_5k|", "fixed|complete"))
    outputDir.set(layout.buildDirectory.dir("generated/voiceAssets"))
}

android {
    namespace = "com.apanizza.pushups_tracker.wear"
    compileSdk = 36

    defaultConfig {
        // Same applicationId as the phone app: required by the Wearable Data Layer.
        applicationId = "com.apanizza.pushups_tracker"
        minSdk = 30
        targetSdk = 36
        versionCode = 1
        versionName = "0.1.0"
        buildConfigField("String", "WATCH_APP_VERSION", "\"0.1.0+1\"")
    }

    signingConfigs {
        if (phoneKeyProperties.isNotEmpty()) {
            create("konatus") {
                keyAlias = phoneKeyProperties.getProperty("keyAlias")
                keyPassword = phoneKeyProperties.getProperty("keyPassword")
                // The phone resolves storeFile relative to android/app.
                storeFile = File(phoneAndroidDir, "app").resolve(phoneKeyProperties.getProperty("storeFile"))
                storePassword = phoneKeyProperties.getProperty("storePassword")
            }
        } else if (debugKeystore.exists()) {
            create("konatus") {
                storeFile = debugKeystore
                storePassword = "android"
                keyAlias = "androiddebugkey"
                keyPassword = "android"
            }
        }
    }

    buildTypes {
        debug {
            signingConfig = signingConfigs.findByName("konatus") ?: signingConfigs.getByName("debug")
        }
        release {
            isMinifyEnabled = false
            signingConfig = signingConfigs.findByName("konatus") ?: signingConfigs.getByName("debug")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
    }

    packaging {
        resources.excludes += setOf("/META-INF/{AL2.0,LGPL2.1}", "/META-INF/versions/9/previous-compilation-data.bin")
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

androidComponents {
    onVariants { variant ->
        variant.sources.assets?.addGeneratedSourceDirectory(generateVoiceAssets, GenerateVoiceAssets::outputDir)
    }
}

ksp {
    arg("room.generateKotlin", "true")
}

dependencies {
    implementation(project(":core"))

    val composeBom = platform(libs.compose.bom)
    implementation(composeBom)
    implementation(libs.compose.ui)
    implementation(libs.compose.ui.graphics)
    implementation(libs.compose.foundation)
    implementation(libs.compose.ui.tooling.preview)
    debugImplementation(libs.compose.ui.tooling)

    implementation(libs.wear.compose.material3)
    implementation(libs.wear.compose.foundation)
    implementation(libs.wear)
    implementation(libs.wear.ongoing)

    implementation(libs.core.ktx)
    implementation(libs.activity.compose)
    // Force a modern fragment: Wear's transitive fragment 1.2.4 trips the fatal
    // InvalidFragmentVersionForActivityResult lint check against activity 1.11.
    implementation(libs.fragment)
    implementation(libs.lifecycle.runtime.compose)
    implementation(libs.lifecycle.viewmodel.compose)
    implementation(libs.lifecycle.service)

    implementation(libs.room.runtime)
    implementation(libs.room.ktx)
    ksp(libs.room.compiler)

    implementation(libs.play.services.wearable)
    implementation(libs.kotlinx.serialization.json)
    implementation(libs.kotlinx.coroutines.android)
    implementation(libs.kotlinx.coroutines.play.services)

    testImplementation(libs.junit)
    testImplementation(kotlin("test-junit"))
}
