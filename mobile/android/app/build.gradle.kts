plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

val origin = providers.environmentVariable("AFTERWORD_API").orNull
    ?: rootProject.file("../../.tools/afterword-api.txt").takeIf { it.exists() }?.readText()?.trim().orEmpty()
require(origin.isEmpty() || Regex("https://[a-zA-Z0-9.-]+(:[0-9]+)?").matches(origin))
android {
    namespace = "cn.afterword.afterword"
    compileSdk = 36
    defaultConfig {
        applicationId = "cn.afterword.afterword"
        manifestPlaceholders["appLabel"] = "Afterword"
        minSdk = 24
        targetSdk = 36
        versionCode = 2
        versionName = "0.2.0"
        buildConfigField("boolean", "ACCOUNTS", (System.getenv("AFTERWORD_ACCOUNTS")=="true").toString())
        buildConfigField("String", "API", "\"$origin\"")
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }
    // 调试证书不一致时，使用隔离包名体验，禁止测试数据进入个人云端。
    buildTypes {
        create("preview") {
            initWith(getByName("debug"))
            matchingFallbacks += "debug"
            applicationIdSuffix = ".preview"
            manifestPlaceholders["appLabel"] = "Afterword 体验版"
            buildConfigField("String", "API", "\"\"")
        }
    }
    sourceSets["main"].assets.directories.add("../../assets")
    testOptions.unitTests.isIncludeAndroidResources = true
    buildFeatures { compose = true; buildConfig = true }
    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    implementation(platform("androidx.compose:compose-bom:2025.10.01"))
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-core")
    implementation("androidx.activity:activity-compose:1.11.0")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.9.4")
    implementation("androidx.navigation:navigation-compose:2.9.5")
    implementation("androidx.media3:media3-exoplayer:1.8.0")
    implementation("androidx.media3:media3-session:1.8.0")
    implementation("androidx.security:security-crypto:1.1.0")
    implementation("io.coil-kt:coil-compose:2.7.0")
    testImplementation("org.robolectric:robolectric:4.15.1")
    testImplementation(platform("androidx.compose:compose-bom:2025.10.01"))
    testImplementation("androidx.compose.ui:ui-test-junit4")
    testImplementation("junit:junit:4.13.2")
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
    androidTestImplementation(platform("androidx.compose:compose-bom:2025.10.01"))
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
}

tasks.withType<Test>().configureEach {
    systemProperty("robolectric.dependency.repo.url", "https://repo.maven.apache.org/maven2")
}
