#!/bin/zsh
# 双击运行。只覆盖安装同一 App，不卸载，不触碰用户图库，也不为新设备做注册。
set -euo pipefail
cd "$(dirname "$0")"
exec /usr/bin/python3 - "$@" <<'PY'
import datetime
import json
import pathlib
import plistlib
import subprocess
import sys
import tempfile

bundle = "com.wxc.personal.FramePort"
home = pathlib.Path.home()
project = pathlib.Path.cwd() / "FramePort.xcodeproj"
check_only = "--check" in sys.argv

def run(*args):
    subprocess.run([str(part) for part in args], check=True)

def read_profile(path):
    # 只读本机 Xcode 已生成的配置，最终签名校验仍由 codesign 和 iOS 执行。
    b = path.read_bytes()
    return plistlib.loads(b[b.index(b"<?xml"):b.index(b"</plist>") + 8])

def describe(profile):
    expiry = profile["ExpirationDate"].replace(tzinfo=datetime.timezone.utc).astimezone()
    print("签名有效至", expiry.strftime("%Y-%m-%d %H:%M %Z"), flush=True)

def phone_for_install(devices):
    # 无线设备必须已配对并且能被 Xcode 访问，不能从已离线设备的历史信息猜测目标。
    candidates = []
    for item in devices:
        hw = item.get("hardwareProperties", {})
        link = item.get("connectionProperties", {})
        if hw.get("reality") != "physical" or hw.get("productType") != "iPhone18,1" or not hw.get("udid"):
            continue
        transport = link.get("transportType")
        if link.get("pairingState") != "paired" or transport not in ("wired", "localNetwork", "wireless"):
            continue
        if link.get("tunnelState") not in ("connected", "disconnected") or item.get("deviceProperties", {}).get("developerModeStatus") != "enabled":
            continue
        candidates.append((hw["udid"], transport))
    if len(candidates) != 1:
        sys.exit("未找到唯一可用的 iPhone 17 Pro。请解锁已配对的手机，和 Mac 连同一 Wi-Fi。若无法发现，请用数据线连接并确认开发者模式已开启。")
    return candidates[0]

with tempfile.TemporaryDirectory(prefix="frameport-install-") as folder:
    path = pathlib.Path(folder)
    devices = path / "devices.json"
    run("xcrun", "devicectl", "list", "devices", "--quiet", "--timeout", 15, "--json-output", devices)
    device, transport = phone_for_install(json.loads(devices.read_text())["result"]["devices"])
    teams = {}
    for directory in [home / "Library/Developer/Xcode/UserData/Provisioning Profiles", home / "Library/MobileDevice/Provisioning Profiles"]:
        for entry in directory.glob("*.mobileprovision"):
            try:
                profile = read_profile(entry)
                team = profile["TeamIdentifier"][0]
                if profile["Entitlements"].get("get-task-allow") and device in profile.get("ProvisionedDevices", []) and profile["Entitlements"].get("application-identifier") == team + "." + bundle:
                    if team not in teams or teams[team]["ExpirationDate"] < profile["ExpirationDate"]:
                        teams[team] = profile
            except (ValueError, KeyError, IndexError, OSError, plistlib.InvalidFileException):
                continue
    if len(teams) != 1:
        sys.exit("没有唯一匹配这台手机和星辰的开发签名配置。请在 Xcode 中打开 FramePort.xcodeproj，选开发团队和这台手机后运行一次。")
    team, old = next(iter(teams.items()))
    print("已核对 iPhone 17 Pro 与星辰的开发签名配置。连接方式为" + ("数据线" if transport == "wired" else "无线网络") + "。", flush=True)
    describe(old)
    hotspot = "NO" if old.get("LocalProvision") else "YES"
    print("应用内加入相机热点" + ("已开启" if hotspot == "YES" else "未开启。免费团队请在系统设置加入热点。"), flush=True)
    if check_only:
        sys.exit(0)
    build = path / "Build"
    run("xcodebuild", "-quiet", "-project", project, "-scheme", "FramePort", "-configuration", "Release",
        "-destination", "platform=iOS,id=" + device, "-derivedDataPath", build, "-allowProvisioningUpdates",
        "DEVELOPMENT_TEAM=" + team, "FRAMEPORT_HOTSPOT=" + hotspot, "build")
    app = build / "Build/Products/Release-iphoneos/FramePort.app"
    run("codesign", "--verify", "--strict", "--deep", app)
    signed = read_profile(app / "embedded.mobileprovision")
    if device not in signed["ProvisionedDevices"] or signed["Entitlements"]["application-identifier"] != team + "." + bundle:
        sys.exit("签名与手机不匹配，已停止。")
    if hotspot == "YES":
        permissions = plistlib.loads(subprocess.check_output(["codesign", "-d", "--entitlements", ":-", str(app)], stderr=subprocess.DEVNULL))
        for flag in ("com.apple.developer.networking.HotspotConfiguration", "com.apple.developer.networking.wifi-info"):
            if not permissions.get(flag) or not signed["Entitlements"].get(flag):
                sys.exit("安装包缺少 Wi-Fi 权限，请在 Xcode 核对开发团队，已保留原应用。")
    describe(signed)
    if signed["ExpirationDate"] <= datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None):
        sys.exit("Xcode 未签发有效的新配置，已保留原应用。请在 Xcode 核对 Apple 账户并重试。")
    if signed["ExpirationDate"] <= old["ExpirationDate"]:
        print("Xcode 沿用了原签名，本次安装不会延长有效期。", flush=True)
    run("xcrun", "devicectl", "device", "install", "app", "--device", device, "--timeout", "90", app)
    run("xcrun", "devicectl", "device", "info", "apps", "--device", device, "--bundle-id", bundle)
    print("安装完成。如首次运行被拦截，请在手机设置中确认自己的开发者账号。")
PY
