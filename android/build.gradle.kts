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
subprojects {
    project.evaluationDependsOn(":app")
}

// Flutter leaves integration_test, a dev dependency, out of the release APK, but `flutter build apk` runs
// assembleRelease in every project. integration_test's own looked for androidx.test's dynamic versions in every
// repository on each build, and a 429 from Central, which doesn't publish them, failed it (#490).
subprojects {
    if (name == "integration_test") {
        tasks.configureEach { if ("Release" in name) enabled = false }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
