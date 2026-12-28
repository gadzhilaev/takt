plugins {
    id("com.android.application") version "9.1.0" apply false
    // AGP 9.1 built-in Kotlin runtime is 2.2.10; keep the Compose compiler aligned.
    id("org.jetbrains.kotlin.plugin.compose") version "2.2.10" apply false
    id("com.google.devtools.ksp") version "2.3.16" apply false
}
