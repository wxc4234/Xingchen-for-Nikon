#!/usr/bin/env python3
"""Build without an IDE or an online dependency resolver. Uses the Android SDK tools directly."""
import argparse
import os
from pathlib import Path
import re
import secrets
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
import zipfile

root = Path(__file__).resolve().parents[1]
src = root / "app/src/main"
work = root / "build/direct"
build_file = (root / "app/build.gradle").read_text()
sdk = Path(os.environ.get("ANDROID_HOME", os.environ.get("ANDROID_SDK_ROOT", ""))).resolve()
ndk = Path(os.environ.get("ANDROID_NDK_HOME", sdk / "ndk/28.2.13676358"))
cmake = sdk / "cmake/3.22.1/bin"
tools = sdk / "build-tools/36.0.0"
jar = sdk / "platforms/android-36/android.jar"
if not jar.is_file():
    sys.exit("Set ANDROID_HOME to the SDK containing platforms/android-36")
os.environ["PATH"] = os.pathsep.join([str(tools), str(cmake), os.environ["PATH"]])
work.mkdir(exist_ok=True, parents=True)
abis = ("arm64-v8a", "armeabi-v7a", "x86_64")


def setting(name):
    return re.search(r'^\s*' + name + r'\s+"?([^"\s]+)', build_file, re.M)[1]


def run(*args):
    subprocess.run(list(map(str, args)), check=True, cwd=root)


def native(abi, jobs):
    print("Building", abi, flush=True)
    folder = work / abi
    run("cmake", "-G", "Ninja", "-S", src / "cpp", "-B", folder,
        "-DCMAKE_BUILD_TYPE=Release", "-DANDROID_ABI=" + abi, "-DANDROID_STL=c++_static",
        "-DANDROID_PLATFORM=android-" + setting("minSdk"),
        "-DCMAKE_TOOLCHAIN_FILE=" + str(ndk / "build/cmake/android.toolchain.cmake"),
        "-DCMAKE_MAKE_PROGRAM=" + str(cmake / "ninja"))
    run("cmake", "--build", folder, "-j", jobs)
    strip = next((ndk / "toolchains/llvm/prebuilt").glob("*/bin/llvm-strip"))
    out = folder / "stripped.so"
    run(strip, "--strip-unneeded", "-o", out, folder / "libxingchen.so")
    return out


def resources():
    original = ET.parse(src / "AndroidManifest.xml")
    original.getroot().set("package", setting("applicationId"))
    ET.register_namespace("android", "http://schemas.android.com/apk/res/android")
    original.write(work / "AndroidManifest.xml", encoding="utf-8", xml_declaration=True)
    run("aapt2", "compile", "--dir", src / "res", "-o", work / "resources.zip")
    run("aapt2", "link", "-I", jar, "--manifest", work / "AndroidManifest.xml",
        "--min-sdk-version", setting("minSdk"), "--target-sdk-version", setting("targetSdk"),
        "--version-name", setting("versionName"), "--version-code", setting("versionCode"),
        "-A", src / "assets", "--java", work / "gen", "-o", work / "base.apk", work / "resources.zip")


# Gradle 与直接构建使用同一份离线推理库，保留官方 AAR 中的原始字节。
runtime = root / "app/libs/litert-1.4.0.aar"
api = root / "app/libs/litert-api-1.4.0.aar"


def java():
    classes = work / "classes"
    if classes.exists():
        shutil.rmtree(classes)
    classes.mkdir()
    sources = sorted((src / "java").rglob("*.java")) + sorted((work / "gen").rglob("*.java"))
    libraries = []
    for package in (api, runtime):
        target = work / (package.stem + ".jar")
        with zipfile.ZipFile(package) as archive:
            target.write_bytes(archive.read("classes.jar"))
        libraries.append(target)
    classpath = os.pathsep.join(str(path) for path in [jar, *libraries])
    run("javac", "-encoding", "UTF-8", "--release", "11", "-classpath", classpath, "-d", classes, *sources)
    run("jar", "cf", work / "code.jar", "-C", classes, ".")
    run("d8", "--release", "--min-api", setting("minSdk"), "--lib", jar, "--output", work / "dex.zip",
        work / "code.jar", *libraries)


def sign(native_libs):
    local = root / ".local"
    local.mkdir(mode=0o700, exist_ok=True)
    key, password = local / "xingchen.p12", local / "password"
    if not key.exists() and not password.exists():
        with password.open("x") as stream:
            os.chmod(password, 0o600)
            stream.write(secrets.token_urlsafe(40) + "\n")
        run("keytool", "-genkeypair", "-keystore", key, "-alias", "xingchen",
            "-storepass:file", password, "-storetype", "PKCS12",
            "-keyalg", "RSA", "-keysize", "3072", "-validity", "18250",
            "-dname", "CN=Xingchen Android, OU=Personal")
        os.chmod(key, 0o600)
    if not key.is_file() or not password.is_file():
        sys.exit("Incomplete .local signing directory. Restore both files from your private backup.")
    with zipfile.ZipFile(work / "base.apk", "a") as apk:
        with zipfile.ZipFile(work / "dex.zip") as dex:
            for name in dex.namelist():
                if name.endswith(".dex"):
                    apk.writestr(name, dex.read(name), compress_type=zipfile.ZIP_DEFLATED)
        with zipfile.ZipFile(runtime) as archive:
            for abi, lib in native_libs.items():
                apk.write(lib, "lib/" + abi + "/libxingchen.so", compress_type=zipfile.ZIP_STORED)
                binary = abi + "/libtensorflowlite_jni.so"
                apk.writestr("lib/" + binary, archive.read("jni/" + binary), compress_type=zipfile.ZIP_STORED)
    apk = work / ("Xingchen-" + setting("versionName") + ".apk")
    run("zipalign", "-P", "16", "-f", "4", work / "base.apk", work / "aligned.apk")
    run("apksigner", "sign", "--ks", key, "--ks-key-alias", "xingchen", "--ks-pass", "file:" + str(password),
        "--v4-signing-enabled", "false", "--out", apk, work / "aligned.apk")
    run("apksigner", "verify", "--verbose", "--print-certs", apk)
    run("zipalign", "-c", "-P", "16", "4", apk)
    print(apk)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--abi", choices=abis, nargs="+", default=abis)
    parser.add_argument("--jobs", type=int, default=min(os.cpu_count() or 4, 6))
    parser.add_argument("--only", choices=["native", "java"])
    args = parser.parse_args()
    if args.only != "java":
        libraries = {a: native(a, args.jobs) for a in args.abi}
    if args.only != "native":
        resources()
        java()
    if not args.only:
        sign(libraries)
