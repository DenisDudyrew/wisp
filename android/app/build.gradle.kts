import org.gradle.api.tasks.Exec

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

if (file("google-services.json").isFile) {
    apply(plugin = "com.google.gms.google-services")
}

val rustRoot = rootProject.projectDir.parentFile
val generatedKotlin = layout.buildDirectory.dir("generated/source/uniffi/main")
val rustJniLibs = layout.buildDirectory.dir("generated/jniLibs")
val singBoxAar = layout.buildDirectory.file("generated/libbox/libbox.aar")
val licenseAssets = layout.buildDirectory.dir("generated/licenseAssets")

val buildSingBox by tasks.registering(Exec::class) {
    workingDir(rustRoot)
    inputs.file(rustRoot.resolve("scripts/build-android-libbox.sh"))
    inputs.property("ndk", providers.environmentVariable("ANDROID_NDK_HOME").orElse(""))
    outputs.file(singBoxAar)
    commandLine("bash", "scripts/build-android-libbox.sh", singBoxAar.get().asFile.absolutePath)
}

val copyLicenses by tasks.registering(Sync::class) {
    dependsOn(buildSingBox)
    into(licenseAssets)
    into("licenses") {
        from(rustRoot.resolve("LICENSE")) { rename { "wisp.txt" } }
        from(rustRoot.resolve("vendor/sing-box/LICENSE")) { rename { "sing-box.txt" } }
    }
}

val buildRustCore by tasks.registering {
    val targets = mapOf(
        "arm64-v8a" to "aarch64-linux-android",
        "x86_64" to "x86_64-linux-android"
    )
    inputs.files(fileTree(rustRoot.resolve("core")) {
        include("src/**", "Cargo.toml", "Cargo.lock", "uniffi.toml")
    })
    inputs.property("ndk", providers.environmentVariable("ANDROID_NDK_HOME").orElse(""))
    outputs.dir(generatedKotlin)
    outputs.dir(rustJniLibs)
    doLast {
        val ndk = System.getenv("ANDROID_NDK_HOME") ?: System.getenv("ANDROID_NDK_ROOT")
            ?: error("ANDROID_NDK_HOME must point to the installed Android NDK")
        val host = if (System.getProperty("os.name").lowercase().contains("mac")) "darwin-x86_64" else "linux-x86_64"
        val toolchain = file("$ndk/toolchains/llvm/prebuilt/$host/bin")
        val bindgen = System.getenv("UNIFFI_BINDGEN") ?: "uniffi-bindgen"
        targets.forEach { (abi, target) ->
            val clangTriple = if (abi == "arm64-v8a") "aarch64-linux-android" else "x86_64-linux-android"
            val cc = toolchain.resolve("${clangTriple}26-clang").absolutePath
            exec {
                workingDir(rustRoot)
                environment("CC_$target", cc)
                environment("CARGO_TARGET_${target.uppercase().replace('-', '_')}_LINKER", cc)
                commandLine("cargo", "build", "--manifest-path", "core/Cargo.toml", "--locked", "--release", "--target", target)
            }
            val lib = rustRoot.resolve("core/target/$target/release/libwisp_core.so")
            val out = rustJniLibs.get().file("$abi/libwisp_core.so").asFile
            out.parentFile.mkdirs()
            lib.copyTo(out, overwrite = true)
        }
        exec {
            workingDir(rustRoot.resolve("core"))
            commandLine(bindgen, "generate", "--library", "target/aarch64-linux-android/release/libwisp_core.so", "--language", "kotlin", "--out-dir", generatedKotlin.get().asFile.absolutePath)
        }
    }
}

android {
    namespace = "net.stealthsurf.wisp"
    compileSdk = 36
    buildToolsVersion = "36.0.0"
    defaultConfig {
        applicationId = "com.denisdudyrew.wisp"
        minSdk = 26
        targetSdk = 36
        versionCode = 22
        versionName = rootProject.file("../Version.xcconfig").readText().substringAfter('=').trim()
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
    }
    sourceSets["main"].java.srcDir(generatedKotlin)
    sourceSets["main"].jniLibs.srcDir(rustJniLibs)
    sourceSets["main"].assets.srcDir(licenseAssets)
    buildFeatures { compose = true; buildConfig = true }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

dependencies {
    implementation("com.google.zxing:core:3.5.3@jar")
    implementation(files(singBoxAar).builtBy(buildSingBox))
    implementation("androidx.activity:activity-compose:1.12.0")
    implementation("androidx.compose.material3:material3:1.4.0")
    implementation("androidx.compose.animation:animation:1.9.4")
    implementation("androidx.compose.ui:ui:1.9.4")
    implementation("androidx.compose.ui:ui-tooling-preview:1.9.4")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.9.4")
    implementation("com.google.firebase:firebase-messaging:25.0.1")
    implementation("net.java.dev.jna:jna:5.17.0@aar")
    debugImplementation("androidx.compose.ui:ui-tooling:1.9.4")
}

tasks.named("preBuild").configure { dependsOn(buildRustCore, buildSingBox, copyLicenses) }
