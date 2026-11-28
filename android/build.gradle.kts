allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
// Old Flutter plugins (e.g. on_audio_query_android 1.1.0) don't declare an
// Android `namespace`, which current Android Gradle Plugin versions require.
// Fill it in from the plugin's group so we don't have to patch the pub cache.
subprojects {
    plugins.withId("com.android.library") {
        val android = extensions.findByName("android") ?: return@withId
        try {
            val current = android.javaClass.getMethod("getNamespace").invoke(android) as String?
            if (current.isNullOrBlank()) {
                val ns = when (project.name) {
                    "on_audio_query_android" -> "com.lucasjosino.on_audio_query"
                    else -> project.group.toString()
                }
                android.javaClass.getMethod("setNamespace", String::class.java).invoke(android, ns)
            }
        } catch (e: Exception) {
            logger.warn("Could not set namespace for ${project.name}: ${e.message}")
        }
    }

    // Some plugins pin an old compileSdk (file_picker: 34), but their dependencies
    // now need 36+. Registered here — before the plugin is applied — so it runs
    // before the Android Gradle Plugin's own afterEvaluate reads the value.
    afterEvaluate {
        if (!plugins.hasPlugin("com.android.library")) return@afterEvaluate
        val android = extensions.findByName("android") ?: return@afterEvaluate
        try {
            val sdk = android.javaClass.getMethod("getCompileSdkVersion").invoke(android) as String?
            val level = sdk?.removePrefix("android-")?.toIntOrNull() ?: 0
            if (level < 36) {
                android.javaClass.getMethod("compileSdkVersion", Int::class.javaPrimitiveType)
                    .invoke(android, 36)
                logger.lifecycle("compileSdk for ${project.name}: $level -> 36")
            }
        } catch (e: Exception) {
            logger.warn("Could not set compileSdk for ${project.name}: ${e.message}")
        }

        // whisper_ggml pins NDK 29 (not installed / license not accepted here);
        // build its native code with the NDK the app already uses.
        if (project.name == "whisper_ggml") {
            try {
                android.javaClass.getMethod("setNdkVersion", String::class.java)
                    .invoke(android, "28.2.13676358")
                logger.lifecycle("ndkVersion for whisper_ggml -> 28.2.13676358")
            } catch (e: Exception) {
                logger.warn("Could not set ndkVersion for whisper_ggml: ${e.message}")
            }
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
