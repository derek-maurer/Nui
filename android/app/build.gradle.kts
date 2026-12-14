import org.gradle.api.GradleException

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
    id("com.google.devtools.ksp")
}

val uploadStoreFile = providers.environmentVariable("NUI_UPLOAD_STORE_FILE")
val uploadStorePassword = providers.environmentVariable("NUI_UPLOAD_STORE_PASSWORD")
val uploadKeyAlias = providers.environmentVariable("NUI_UPLOAD_KEY_ALIAS")
val uploadKeyPassword = providers.environmentVariable("NUI_UPLOAD_KEY_PASSWORD")
val hasUploadSigning = listOf(
    uploadStoreFile,
    uploadStorePassword,
    uploadKeyAlias,
    uploadKeyPassword,
).all { it.isPresent }

gradle.taskGraph.whenReady {
    val packagesRelease = allTasks.any { task ->
        val name = task.name.lowercase()
        name.contains("release") && (
            name.startsWith("bundle") ||
                name.startsWith("package") ||
                name.startsWith("assemble") ||
                name.startsWith("install")
            )
    }
    if (packagesRelease && !hasUploadSigning) {
        throw GradleException(
            "Release builds require NUI_UPLOAD_STORE_FILE, NUI_UPLOAD_STORE_PASSWORD, " +
                "NUI_UPLOAD_KEY_ALIAS and NUI_UPLOAD_KEY_PASSWORD.",
        )
    }
}

android {
    namespace = "com.morphdev.OpenNativeUI"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.morphdev.OpenNativeUI"
        minSdk = 24
        targetSdk = 35
        versionCode = providers.environmentVariable("NUI_VERSION_CODE")
            .orNull?.toIntOrNull() ?: 1
        versionName = providers.environmentVariable("NUI_VERSION_NAME")
            .orNull ?: "1.0.0"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    signingConfigs {
        if (hasUploadSigning) {
            create("upload") {
                storeFile = file(uploadStoreFile.get())
                storePassword = uploadStorePassword.get()
                keyAlias = uploadKeyAlias.get()
                keyPassword = uploadKeyPassword.get()
            }
        }
    }

    buildTypes {
        release {
            isDebuggable = false
            isMinifyEnabled = true
            isShrinkResources = true
            signingConfig = if (hasUploadSigning) {
                signingConfigs.getByName("upload")
            } else {
                null
            }
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    buildFeatures {
        compose = true
    }
}

dependencies {
    implementation(project(":core"))

    implementation(platform("androidx.compose:compose-bom:2025.12.00"))
    implementation("androidx.activity:activity-compose:1.9.0")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("org.jetbrains:markdown:0.7.3")
    implementation("io.coil-kt:coil-compose:2.7.0")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.9.4")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.9.4")
    implementation("androidx.lifecycle:lifecycle-viewmodel-ktx:2.9.4")
    implementation("androidx.core:core-ktx:1.18.0")
    implementation("androidx.room:room-runtime:2.7.2")
    implementation("androidx.room:room-ktx:2.7.2")
    ksp("androidx.room:room-compiler:2.7.2")
    androidTestImplementation("androidx.room:room-testing:2.7.2")

    debugImplementation("androidx.compose.ui:ui-tooling")
    testImplementation("junit:junit:4.13.2")
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("androidx.test.espresso:espresso-core:3.7.0")
    androidTestImplementation(platform("androidx.compose:compose-bom:2025.12.00"))
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
}
