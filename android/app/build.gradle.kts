plugins {
    id("com.android.application") version "8.9.2"
    id("org.jetbrains.kotlin.android") version "2.1.20"
    id("org.jetbrains.kotlin.plugin.compose") version "2.1.20"
}

val shared = tasks.register<Sync>("syncFlightAssets") {
    from("../../ios/FlightLog") { include("Catalog.json", "LandMask.png") }
    into(layout.buildDirectory.dir("shared/assets"))
}
val icon = tasks.register<Sync>("syncFlightIcon") {
    from("../../ios/FlightLog/Assets.xcassets/AppIcon.appiconset/icon.png")
    into(layout.buildDirectory.dir("shared/res/drawable-nodpi"))
}
android {
    namespace = "com.henryji.flightlog"
    compileSdk = 35
    defaultConfig {
        applicationId = "com.henryji.flightlog"
        minSdk = 29
        targetSdk = 35
        versionCode = 30001
        versionName = "3.0.1"
    }
    sourceSets["main"].apply {
        assets.srcDir(layout.buildDirectory.dir("shared/assets"))
        res.srcDir(layout.buildDirectory.dir("shared/res"))
    }
    buildFeatures { compose = true }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}
tasks.named("preBuild") { dependsOn(shared, icon) }
dependencies {
    implementation("org.maplibre.gl:android-sdk:11.11.0")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation(platform("androidx.compose:compose-bom:2025.04.01"))
    implementation("androidx.activity:activity-compose:1.10.1")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-core:1.7.8")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.7")
    implementation("androidx.lifecycle:lifecycle-viewmodel-ktx:2.8.7")
    implementation("androidx.datastore:datastore-preferences:1.1.4")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
}
