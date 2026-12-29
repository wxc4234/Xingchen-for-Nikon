#!/usr/bin/env python3
"""Build a separate, same-key instrumentation APK. Never adds test actions to the shipping app."""
import os
import shutil
import zipfile
from build import work, root, jar, run

folder = work / "qa"
folder.mkdir(exist_ok=True)
(folder / "AndroidManifest.xml").write_text("""<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    package="com.wxc.xingchen.qa">
    <application android:label="星辰 QA" />
    <instrumentation android:name="com.wxc.xingchen.QualityCheck" android:targetPackage="com.wxc.xingchen"/>
</manifest>
""")
run("aapt2", "link", "-I", jar, "--manifest", folder / "AndroidManifest.xml",
    "--min-sdk-version", "29", "--target-sdk-version", "36", "-o", folder / "qa.apk")
classes = folder / "classes"
if classes.exists():
    shutil.rmtree(classes)
classes.mkdir()
run("javac", "-encoding", "UTF-8", "--release", "11", "-classpath",
    str(jar) + os.pathsep + str(work / "code.jar"), "-d", classes,
    *sorted((root / "app/src/androidTest").rglob("*.java")))
run("jar", "cf", folder / "test.jar", "-C", classes, ".")
run("d8", "--min-api", "29", "--lib", jar, "--classpath", work / "code.jar",
    "--output", folder / "classes.zip", folder / "test.jar")
with zipfile.ZipFile(folder / "qa.apk", "a") as apk, zipfile.ZipFile(folder / "classes.zip") as dex:
    apk.writestr("classes.dex", dex.read("classes.dex"))
run("zipalign", "-f", "4", folder / "qa.apk", folder / "aligned.apk")
run("apksigner", "sign", "--ks", root / ".local/xingchen.p12", "--ks-key-alias", "xingchen",
    "--ks-pass", "file:" + str(root / ".local/password"), "--v4-signing-enabled", "false",
    "--out", folder / "signed.apk", folder / "aligned.apk")
