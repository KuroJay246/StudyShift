allprojects {
    repositories {
        google()
        mavenCentral()
        exclusiveContent {
            forRepository { maven { url = uri("https://jitpack.io") } }
            filter { includeModule("cz.adaptech.tesseract4android", "tesseract4android") }
        }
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

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}

// flutter_local_notifications 21.0.0 has no before-delivery callback. Compile
// a build-local copy of its receiver, keeping its cache cleanup on both paths.
// Never modify the shared pub cache or the receiver identity of existing alarms.
project(":flutter_local_notifications") {
    val receiver = file("src/main/java/com/dexterous/flutterlocalnotifications/ScheduledNotificationReceiver.java")
    val show = "FlutterLocalNotificationsPlugin.showNotification(context, notificationDetails);"
    val guarded = "if (ReminderDelivery.shouldPost(notificationDetails, System.currentTimeMillis())) { $show }"
    val generated = layout.buildDirectory.dir("generated/studyshift/reminder")
    val prepare = tasks.register<Copy>("prepareStudyShiftReminderReceiver") {
        from(receiver)
        into(generated)
        inputs.property("deliveryGuard", guarded)
        doFirst {
            val text = receiver.readText()
            check(text.split(show).size == 2 &&
                text.indexOf("FlutterLocalNotificationsPlugin.scheduleNextNotification(") > text.indexOf(show)) {
                "Review the StudyShift delivery guard against the installed notifications plugin."
            }
        }
        filter { line: String -> line.replace(show, guarded) }
    }
    pluginManager.withPlugin("com.android.library") {
        val mainJava = extensions.getByName("android").withGroovyBuilder {
            "getSourceSets"()!!.withGroovyBuilder {
                "getByName"("main")!!.withGroovyBuilder { "getJava"() }
            }
        }
        mainJava!!.withGroovyBuilder {
            "srcDir"(generated.get().asFile)
            "srcDir"(rootProject.file("reminders"))
        }
    }
    tasks.matching { it.name == "preBuild" }.configureEach { dependsOn(prepare) }
    tasks.withType<JavaCompile>().configureEach {
        if (name.endsWith("JavaWithJavac") && !name.contains("Test")) {
            dependsOn(prepare)
            exclude { it.file == receiver }
        }
    }
}
