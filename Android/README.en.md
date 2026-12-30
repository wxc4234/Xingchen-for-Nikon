# Xingchen for Nikon · Android

[简体中文](README.md) · **English** · [Project overview](../README.en.md) · [iOS guide](../iOS/README.en.md)

Xingchen (星辰) 1.2.0 runs on Android 10 or later. The app uses Java for the interface and camera connection, and C++ with LibRaw to develop NEF files. Its package name is `com.wxc.xingchen`.

[Download the signed Android 1.2.0 APK](https://github.com/wxc4234/Xingchen-for-Nikon/releases/download/v1.4.0/Xingchen-1.2.0.apk) to update an earlier official build. The bundled LiteRT runtime and MediaPipe models work offline.

## Build the app

Open the [Android project](.) in Android Studio or use the [direct build script](tools/build.py). The Gradle debug variant adds `.dev` to the application ID. The following instructions use the direct build, which produces a signed APK.

| Tool | Version used |
| --- | --- |
| JDK | 17 |
| Python | 3.10 or later |
| Android SDK Platform | 36 |
| Android SDK Build Tools | 36.0.0 |
| Android NDK | 28.2.13676358 |
| CMake | 3.22.1 with Ninja |
| Android SDK Platform Tools | `adb` for installation and emulator tests |

Set `ANDROID_HOME` to your Android SDK directory and put the JDK tools on `PATH`. From the repository root, run the following in a shell.

```sh
cd Android
python3 tools/build.py
```

The output is `build/direct/Xingchen-1.2.0.apk`. The default build includes `arm64-v8a`, `armeabi-v7a` and `x86_64`. It checks the bundled LibRaw source archive, compiles the native libraries, aligns the APK for 16 KiB pages, signs it and verifies the result. For an ARM64-only build, run `python3 tools/build.py --abi arm64-v8a` instead.

**Signing and updates.** The first direct build creates `.local/xingchen.p12` and `.local/password`. Back up both privately and keep them out of Git. Rebuilding from a clean checkout without these files generates a different signing key. Android requires the same signature for an in-place update. Removing the app also removes its local library and edits.

## Import photos

Try the [built-in samples and demo camera](../README.en.md#try-the-demo) or tap **导入照片 → 文件或读卡器** (Import photos → Files or card reader). You can also share photos to Xingchen from another app. You can manually import up to 150 photos at a time, each up to 180 MiB. The library detects duplicate files by content.

### Connect and transfer

1. [Connect to the Z50II](../README.en.md#connect-a-camera). Choose **加入并记住相机 Wi-Fi** to remember a direct connection, or **路由器 STA** for a shared router. The default direct address is `192.168.1.1`. Xingchen connects to a local IPv4 address without scanning your network.
2. In both **相机相册** (Camera album) and **图库** (Library), tap a photo to open it, swipe to move between photos and double-tap or pinch to zoom. Tap **选择** (Select), then drag sideways across photos. Keep your finger down and move up or down to cover multiple rows. Hold at an edge to scroll. Drag back to undo part of the selection or start on a selected photo to deselect a range. The camera album loads more photos as you scroll. If the camera supports partial reads and the NEF contains suitable previews, Xingchen reads an embedded JPEG and requests a larger one on zoom. Downloading the original still gives you the NEF. Select All applies to loaded photos. Tap **下载** to open the queue. Wi-Fi photo downloads are limited to 160 MiB per photo.
3. Use **边拍边传** (Auto transfer) to receive new photos. The default filter accepts RAW files only. For the JPEG-only demo, select **全部** (All) or **JPEG / HEIF**.
4. Open **遥控** (Remote) for live view, focus, shutter release, timer and camera settings. Arrows indicate editable settings. The camera mode determines which controls are available.

Wi-Fi carries PTP/IP commands and events over two connections. Bluetooth is optional. Choose **查找蓝牙相机** (Find Bluetooth camera) for discovery and basic device information. The app requests nearby-device access on Android 12 or later. Android 10 and 11 require location permission and location services for scanning. Bluetooth does not transfer images, wake the hotspot or implement SnapBridge pairing.

### Resume a batch

Keep Xingchen in the foreground. Switching apps stops remote control and pauses segmented downloads after the current read. If Android closes the process, reopen the queue, reconnect to the same camera and tap **继续 / 重试** (Resume / Retry).

After a Wi-Fi interruption, keep the app in the foreground while it waits for Wi-Fi and retries within a time limit. It checks the camera’s identity before resuming active jobs. With partial reads, the app adapts block sizes from 1 to 8 MiB and checks up to 16 KiB before the checkpoint. It restarts the current image if it cannot verify the checkpoint or the camera only supports whole-file reads.

Downloads take priority over thumbnails and live view. A busy response can trigger retries for safe reads. Recovery does not repeat shutter, focus or settings commands. Manually disconnecting stops automatic reconnection.

## Shooting, USB import and storage

- In **遥控** (Remote), use the live histogram, group timer and post-shot review. Tap-to-focus needs compatible camera controls and coordinates. The yellow box indicates where you tapped. Confirm focus on the camera.
- Choose **导入照片 → USB 直连相机** for a read-only import from a compatible camera in MTP/PTP mode. Allow access when prompted. You can also use a card reader.
- MOV, MP4 and M4V originals appear in **图库 → 视频**. Playback depends on the system decoder. For Wi-Fi, files need a known size below 4 GiB and the camera must allow partial reads for files over 160 MiB. Select **视频** explicitly for automatic video transfer.
- In **图库 → 空间与备份**, create a `.starbackup` archive or merge one into the library. Backups can contain location metadata and face masks. **Store them privately. They are unencrypted and can only be restored on the same platform.**

## Edit and export

- Choose **RAW 显影** (RAW development) to adjust exposure, temperature, tint, noise reduction and highlight recovery. Moving a slider gives a quick preview. Release it for a fresh render. **机内色彩** (Camera colors) displays the JPEG preview embedded in the NEF.
- Try the 19 filters or use **滤镜 → 我的** (Filters → My presets) to import a 3D `.cube` LUT with a grid size of 2–65, input range of 0–1 and size up to 25 MiB. The Nikon Imaging Cloud shortcut opens its website.
- In **裁切 → 自由** (Crop → Free), drag a corner or edge to resize and drag inside to move the selection. **水印 → Nikon 参数水印** adds camera settings from each image. You can edit missing fields or choose a signature.
- **图库** (Library) supports favorites, ratings, groups, filtering, batch edits and undoing the last batch. Applying a color recipe leaves each photo’s crop, RAW settings and manual camera details intact.

Open **保存与分享** (Save & Share) to export.

| Format | Folder | What it contains |
| --- | --- | --- |
| JPEG or PNG | `Pictures/星辰` | A rendered photo with edits, crop, frame and watermark. JPEG can include shooting settings and date without copying GPS data. |
| Original (原件) | `Download/星辰` | An unchanged file with its original metadata, which may include location. |
| 16-bit RGB TIFF | `Download/星辰` | A full-frame RAW development using only the RAW panel settings. Use JPEG or PNG for filters, crops and watermarks. |

You can also share through Android or explicitly upload to a chosen HTTPS WebDAV folder. The app does not save the WebDAV password in its preferences.

## Smart Looks, masks and selection

- In **智能出片**, compare three suggestions or match a reference photo. Save a personal filter to preview or apply it to a batch without replacing existing manual edits. Share smart colors as JSON v1, or include professional color adjustments with v2. A `.cube` export contains the global transform at the current strength.
- Use **局部** for face, skin, people, sky or background adjustments. Refine the mask with a brush or use a gradient or radial mask. **专业** provides HSL, RGB curves, color grading and dehaze. Find perspective under **裁切**.
- In **图库 → 智能选片**, compare a burst and review sharpness, clipping and eye-state suggestions. Confirming updates the selection only. A friend can also send you filenames to match using **好友选片**.

## Tests

Run these commands from `Android/`. [The transport test](tools/check_ptp.py) uses the production Java PTP code and a temporary local camera server. It exercises busy responses, partial and whole-file transfers, interrupted reads, checkpoint validation, switching cameras and sending the shutter command only once.

```sh
python3 tools/check_ptp.py
```

The default test uses synthetic data. For byte-for-byte comparisons, set `NEF_DIR` to the directory containing the [three public NEF files](../README.en.md#nef-test-files) and run `python3 tools/check_ptp.py "$NEF_DIR"`.

To use the Android Emulator with a local camera, run `python3 tools/camera_fixture.py "$NEF_DIR"` on the host. Enter `10.0.2.2` as the camera address in the emulator only. The [fixture](tools/camera_fixture.py) listens on the host loopback interface. Stop it with Ctrl+C.

### Test RAW processing in an emulator

The [instrumentation suite](app/src/androidTest/java/com/wxc/xingchen/QualityCheck.java) writes sample images to the test library. Use a dedicated emulator and the direct APK built above. Set `ANDROID_SERIAL` to the emulator’s serial from `adb devices` and `NEF_DIR` to the sample directory.

```sh
(
    set -eu
    : "${ANDROID_SERIAL:?Select a test emulator}"
    : "${NEF_DIR:?Set NEF_DIR to the Z50II sample directory}"
    test "$(adb -s "$ANDROID_SERIAL" shell getprop ro.kernel.qemu | tr -d '\r')" = 1
    python3 tools/check_android.py
    adb -s "$ANDROID_SERIAL" install -r build/direct/Xingchen-1.2.0.apk
    adb -s "$ANDROID_SERIAL" install -r build/direct/qa/signed.apk
    target=/sdcard/Android/data/com.wxc.xingchen/files/fixtures
    adb -s "$ANDROID_SERIAL" shell mkdir -p "$target"
    adb -s "$ANDROID_SERIAL" push \
        "$NEF_DIR/DSC_0060_DX_Lossless.NEF" \
        "$NEF_DIR/DSC_0061_DX_HE_Star.NEF" \
        "$NEF_DIR/DSC_0062_DX_HE.NEF" "$target/"
    adb -s "$ANDROID_SERIAL" shell am instrument -w com.wxc.xingchen.qa/com.wxc.xingchen.QualityCheck
)
```

Look for `PASS` in the output. The suite covers the three NEF compression modes, original file integrity, 16-bit TIFF, filters, reversible enhancement, free cropping and all nine watermark styles. It has run on an Android 16 ARM64 emulator.

[Project license](../LICENSE) · [LibRaw, fonts and other notices](../THIRD_PARTY_NOTICES.en.md)
