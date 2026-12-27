import java.io.FileInputStream
import java.util.Properties
import java.util.zip.ZipFile

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing comes from android/key.properties, which is gitignored and
// lives outside version control together with the keystore file.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.jidar.jidar"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.jidar.jidar"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            // Signed with the release keystore when key.properties is present;
            // otherwise the debug key is used so local release builds still run.
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("androidx.biometric:biometric:1.1.0")
}

// cargokit logs a failed Rust build without failing Gradle, which once let an
// APK ship without libjidar_core.so. Check the packaged APKs so a broken
// native build fails the build instead of the app at launch.
fun registerJidarCoreCheck(buildType: String) {
    val cap = buildType.replaceFirstChar { it.uppercase() }
    val checkName = "verifyJidarCore$cap"
    tasks.register(checkName) {
        dependsOn("package$cap")
        doLast {
            val apkDir = layout.buildDirectory.dir("outputs/apk/$buildType").get().asFile
            val apks = apkDir.listFiles { file -> file.isFile && file.name.endsWith(".apk") }
                ?: emptyArray()
            if (apks.isEmpty()) {
                throw GradleException("No APKs found in $apkDir to verify the native core.")
            }
            for (apk in apks) {
                val names = ArrayList<String>()
                ZipFile(apk).use { zip ->
                    val entries = zip.entries()
                    while (entries.hasMoreElements()) {
                        names.add(entries.nextElement().name)
                    }
                }
                val missing = ArrayList<String>()
                for (name in names) {
                    if (!name.startsWith("lib/") || !name.endsWith("/libflutter.so")) continue
                    val abi = name.removePrefix("lib/").substringBefore("/")
                    if (!names.contains("lib/$abi/libjidar_core.so")) {
                        missing.add(abi)
                    }
                }
                if (missing.isNotEmpty()) {
                    throw GradleException(
                        "${apk.name} has no libjidar_core.so for ${missing.joinToString()}. " +
                            "The Rust core build failed - see docs/BUILD.md for the Android " +
                            "build requirements (Unix-path Perl and make on PATH).",
                    )
                }
            }
        }
    }
    tasks.matching { it.name == "assemble$cap" }.configureEach {
        dependsOn(checkName)
    }
}

afterEvaluate {
    registerJidarCoreCheck("debug")
    registerJidarCoreCheck("release")
}
