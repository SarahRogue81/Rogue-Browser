import com.android.build.api.artifact.SingleArtifact
import com.android.build.api.variant.ApplicationAndroidComponentsExtension
import com.android.build.api.variant.BuiltArtifactsLoader
import java.io.File
import java.io.FileInputStream
import java.util.Properties
import org.gradle.api.DefaultTask
import org.gradle.api.file.DirectoryProperty
import org.gradle.api.file.RegularFileProperty
import org.gradle.api.provider.Property
import org.gradle.api.tasks.InputFiles
import org.gradle.api.tasks.Internal
import org.gradle.api.tasks.OutputFile
import org.gradle.api.tasks.PathSensitive
import org.gradle.api.tasks.PathSensitivity
import org.gradle.api.tasks.TaskAction

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

val releaseStoreFilePath: String? =
    keystoreProperties.getProperty("storeFile") ?: System.getenv("ROGUE_KEYSTORE_PATH")
val releaseStorePassword: String? =
    keystoreProperties.getProperty("storePassword") ?: System.getenv("ROGUE_STORE_PASSWORD")
val releaseKeyPassword: String? =
    keystoreProperties.getProperty("keyPassword") ?: System.getenv("ROGUE_KEY_PASSWORD")
val releaseKeyAlias: String? =
    keystoreProperties.getProperty("keyAlias") ?: System.getenv("ROGUE_KEY_ALIAS")

android {
    namespace = "io.github.sarahrogue81.rogue_browser"
    compileSdk = 37
    // NDK r30, the stable LTS. The ubuntu-latest Actions image ships this
    // exact version, so CI builds without downloading an NDK.
    ndkVersion = "30.0.16248370"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.sarahrogue81.rogue_browser"
        minSdk = 37
        targetSdk = 37
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        ndk {
            abiFilters.clear()
            abiFilters += listOf("arm64-v8a", "x86_64")
        }
    }

    signingConfigs {
        create("release") {
            if (!releaseStoreFilePath.isNullOrBlank()) {
                val ksFile = File(releaseStoreFilePath)
                storeFile = if (ksFile.isAbsolute) ksFile else rootProject.file(releaseStoreFilePath)
            }
            storePassword = releaseStorePassword
            keyAlias = releaseKeyAlias
            keyPassword = releaseKeyPassword
        }
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
        }
        release {
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }

    testOptions {
        // JVM unit tests (src/test) cover pure-Kotlin logic; any android.* call
        // returns a default instead of throwing "not mocked".
        unitTests.isReturnDefaultValues = true
    }
}

dependencies {
    // Document-start scripts and WebMessageListener isolate content scripts
    // from the page (see ContentScriptBootstrap).
    implementation("androidx.webkit:webkit:1.14.0")

    testImplementation("junit:junit:4.13.2")
    // A real JavaScript engine, to run the content-script bootstrap against
    // a hostile page in JVM tests.
    testImplementation("org.graalvm.polyglot:polyglot:24.2.2")
    testImplementation("org.graalvm.polyglot:js-community:25.6.5.1")
    // Real org.json for unit tests (android.jar only ships stubs).
    testImplementation("org.json:json:20250517")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

abstract class CopyRogueApkTask : DefaultTask() {
    @get:InputFiles
    @get:PathSensitive(PathSensitivity.RELATIVE)
    abstract val apkFolder: DirectoryProperty

    @get:Internal
    abstract val builtArtifactsLoader: Property<BuiltArtifactsLoader>

    @get:OutputFile
    abstract val targetApk: RegularFileProperty

    @TaskAction
    fun copyApk() {
        val folder = apkFolder.get()
        val artifacts = builtArtifactsLoader.get().load(folder)
            ?: error("Cannot load built APK artifacts in $folder")
        val element = artifacts.elements.singleOrNull()
            ?: error("Expected a single fat APK artifact, found ${artifacts.elements.size}")
        val sourceFile = File(element.outputFile)
        val destFile = targetApk.get().asFile
        destFile.parentFile.mkdirs()
        sourceFile.copyTo(destFile, overwrite = true)
    }
}

extensions.getByType<ApplicationAndroidComponentsExtension>().onVariants { variant ->
    val capName = variant.name.replaceFirstChar { it.uppercase() }
    val copyTask = tasks.register<CopyRogueApkTask>("copyRogue${capName}Apk") {
        apkFolder.set(variant.artifacts.get(SingleArtifact.APK))
        builtArtifactsLoader.set(variant.artifacts.getBuiltArtifactsLoader())
        targetApk.set(layout.buildDirectory.file("outputs/flutter-apk/Rogue-Browser-${variant.name}.apk"))
    }
    tasks.matching { it.name == "assemble$capName" }.configureEach {
        finalizedBy(copyTask)
    }
}
