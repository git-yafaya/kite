import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 调试和单元测试不需要正式签名。缺少发布密钥时禁止生成未签名的正式包。
val signingFile = rootProject.file("key.properties")
if (!signingFile.isFile) {
    tasks.matching { it.name == "preReleaseBuild" }.configureEach {
        doFirst { throw GradleException("构建正式包需要 android/key.properties 和对应的签名密钥") }
    }
}

android {
    namespace = "com.yafaya.kite"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.yafaya.kite"
        // libbox 仅编译 arm64。Flutter 默认还会打入其他架构的插件库。
        ndk {
            abiFilters.clear()
            abiFilters.add("arm64-v8a")
        }
        // 默认网络监听用到 registerBestMatchingNetworkCallback (Android 12)
        minSdk = 31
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
            if (!signingFile.isFile) return@create
            val signing = Properties().apply { signingFile.inputStream().use(::load) }
            storeFile = file(signing.getProperty("storeFile"))
            storePassword = signing.getProperty("storePassword")
            keyAlias = signing.getProperty("keyAlias")
            keyPassword = signing.getProperty("keyPassword")
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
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
    // 由 scripts/build_libbox.sh 生成
    implementation(files("libs/libbox.aar"))
    // 本地 JVM 测试使用真实 JSON 实现，Android SDK 的测试桩不能读写 JSON。
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20261213")
}
