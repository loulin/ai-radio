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
// flutter_pcm_sound 3.3.3 still declares compileSdk 33, while its AndroidX
// dependencies require API 34+. Compile the plugin against the app's SDK so
// its AAR metadata check passes without patching the published package.
// Register before evaluationDependsOn(:app) so the project is not evaluated yet.
subprojects {
    afterEvaluate {
        if (name == "flutter_pcm_sound") {
            extensions.findByType<com.android.build.api.dsl.LibraryExtension>()?.let { android ->
                android.compileSdk = 36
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
