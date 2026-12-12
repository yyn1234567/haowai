import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 正式签名信息在 android/key.properties（不进 git）。
// release 构建必须用它；缺文件直接失败，绝不会产出 debug 签名的发布包。
// 本地调试用 `flutter build apk --debug`，或显式 -PallowDebugSigning=true。
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
val hasReleaseKey = keystorePropertiesFile.exists()
if (hasReleaseKey) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}
val allowDebugSigning =
    (project.findProperty("allowDebugSigning") as String?)?.toBoolean() ?: false
val missingKeyMessage = "缺少 app/android/key.properties：release 构建必须使用正式签名。"
val needsReleaseSigning = !hasReleaseKey && !allowDebugSigning

// 缺签名时，只要本次构建涉及 release 就直接失败，不产出 unsigned/debug 包。
if (needsReleaseSigning) {
    gradle.taskGraph.whenReady {
        if (allTasks.any { it.project == project && it.name.contains("Release") }) {
            throw GradleException(missingKeyMessage)
        }
    }
}

android {
    namespace = "com.yyn123.board"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.yyn123.board"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = rootProject.file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            signingConfig = when {
                hasReleaseKey -> signingConfigs.getByName("release")
                allowDebugSigning -> signingConfigs.getByName("debug")
                else -> null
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

// 兜底：任何漏网的 release 任务也不产出无签名包。
if (needsReleaseSigning) {
    tasks.configureEach {
        if (name == "assembleRelease" || name == "bundleRelease" || name == "packageRelease") {
            doFirst { throw GradleException(missingKeyMessage) }
        }
    }
}
