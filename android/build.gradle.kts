plugins {
    id("com.android.application") version "8.7.3" apply false
    id("org.jetbrains.kotlin.android") version "2.0.21" apply false
    id("org.jetbrains.kotlin.plugin.compose") version "2.0.21" apply false
}

// Build output stays out of the project folder: iCloud syncs the Desktop and duplicates files mid-build.
allprojects {
    layout.buildDirectory = File(System.getProperty("user.home"), "Library/Caches/drift-build/android/${project.name}")
}
