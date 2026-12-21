plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}
val libraryFixtureScript = rootProject.file("qa/make_library_fixture.py")
val libraryFixtureAssets = layout.buildDirectory.dir("generated/acceptanceAssets")
val generateLibraryFixture = tasks.register<Exec>("generateLibraryFixture") {
    inputs.file(libraryFixtureScript)
    outputs.dir(libraryFixtureAssets)
    commandLine("python3", libraryFixtureScript.absolutePath, libraryFixtureAssets.get().dir("library").asFile.absolutePath)
}
tasks.matching { it.name.startsWith("merge") && it.name.endsWith("AndroidTestAssets") }.configureEach {
    dependsOn(generateLibraryFixture)
}
tasks.withType<Test>().configureEach {
    dependsOn(generateLibraryFixture)
    systemProperty("magictiles.fixture.library", libraryFixtureAssets.get().dir("library").asFile.absolutePath)
}
android {
    namespace = "dev.magictiles.android"
    compileSdk = 35
    ndkVersion = "27.2.12479018"
    externalNativeBuild {
        cmake { path = file("src/main/cpp/CMakeLists.txt"); version = "3.22.1" }
    }
    defaultConfig {
        applicationId = "dev.magictiles.android"
        externalNativeBuild { cmake { arguments += listOf("-DANDROID_STL=c++_static", "-DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON") } }
        minSdk = 26
        manifestPlaceholders["appAuthRedirectScheme"] = "dev.magictiles.android.oauth"
        targetSdk = 35
        versionCode = 1
        versionName = "0.45.12-android.1"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    sourceSets.getByName("main") {
        // Do not ingest a staged MEGA SDK into an app build until native trust is reviewed.
        // Old local .mega-sdk trees must not make account sign-in reachable.
        assets.srcDir(rootProject.file(".phonon-models/assets"))
    }
    sourceSets.getByName("androidTest") {
        assets.srcDir(generateLibraryFixture.map { it.outputs.files.singleFile })
    }
    kotlinOptions { jvmTarget = "17" }
    buildFeatures { compose = true; buildConfig = true }
    packaging { resources.excludes += "/META-INF/{AL2.0,LGPL2.1}" }
}
dependencies {
    val compose = platform("androidx.compose:compose-bom:2024.12.01")
    implementation(compose)
    androidTestImplementation(compose)
    implementation("androidx.exifinterface:exifinterface:1.3.7")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.7")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.animation:animation")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.media3:media3-transformer:1.5.1")
    implementation("androidx.media3:media3-session:1.5.1")
    implementation("androidx.media3:media3-exoplayer:1.5.1")
    implementation("androidx.media3:media3-datasource:1.5.1")
    implementation("io.coil-kt:coil-compose:2.7.0")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.9.0")
    implementation("net.openid:appauth:0.11.1")
    implementation("com.google.android.gms:play-services-auth:21.3.0")
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.23.2")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("com.amazonaws:aws-android-sdk-s3:2.81.1")
    implementation("io.github.tdlib-android:core:0.1.6")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303") // real JSON on JVM-only public-catalog fixtures
    testImplementation("com.squareup.okhttp3:mockwebserver:4.12.0")
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
}
