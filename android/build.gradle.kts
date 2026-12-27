allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val repositoryDirectory = rootProject.layout.projectDirectory.dir("..").asFile
val caBundleLease = "gradle-${java.util.UUID.randomUUID()}"
val dartCommand =
    if (System.getProperty("os.name").startsWith("Windows")) {
        listOf("cmd", "/c", "dart.bat")
    } else {
        listOf("dart")
    }

fun caBundleTask(name: String, command: String) =
    tasks.register<Exec>(name) {
        workingDir(repositoryDirectory)
        commandLine(
            dartCommand +
                listOf("tool/ca_bundle.dart", command, "--token", caBundleLease),
        )
    }

val ensureCaBundle = caBundleTask("ensureCaBundle", "ensure")
val restoreCaBundle = caBundleTask("restoreCaBundle", "restore")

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

gradle.projectsEvaluated {
    allprojects {
        tasks.configureEach {
            if (name == "cargoCore" || name.startsWith("compileFlutterBuild")) {
                dependsOn(ensureCaBundle)
            }
            if (name.startsWith("assemble") || name.startsWith("bundle") || name.endsWith("UnitTest")) {
                finalizedBy(restoreCaBundle)
            }
        }
        tasks.withType<JavaCompile>().configureEach {
            sourceCompatibility = JavaVersion.VERSION_17.toString()
            targetCompatibility = JavaVersion.VERSION_17.toString()
        }
        tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
            compilerOptions {
                jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
