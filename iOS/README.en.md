# Xingchen for Nikon · iOS

[简体中文](README.md) · **English** · [Project overview](../README.en.md) · [Android guide](../Android/README.en.md)

Xingchen (星辰) is a SwiftUI app for iOS 17 and later. The Xcode project and scheme are both named `FramePort`. Version 1.4.0 is build 9. The app uses Core Image for RAW development and keeps its photo library on the device.

## Run in Xcode

1. Open [FramePort.xcodeproj](FramePort.xcodeproj) on a Mac. Select the `FramePort` scheme and an iPhone simulator.
2. Choose **Product → Run**. The home screen shows four sample photos. You can try the [editing walkthrough](../README.en.md#try-the-demo) without a camera or an Apple developer account.
3. To use your own iPhone, select the app target, open **Signing & Capabilities** and select your team. For a fresh install, set an available bundle identifier. Select the paired iPhone as the destination and run the app.

For an unsigned simulator build, run the following from the repository root.

```sh
cd iOS
xcodebuild -project FramePort.xcodeproj -scheme FramePort \
    -configuration Debug -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO build
```

### Updating a personal installation

Use the same team and bundle identifier to update an existing installation. Deleting the app removes its local library and edits. Under [Apple’s Personal Team rules](https://developer.apple.com/help/account/basics/about-your-developer-account/), a free provisioning profile lasts seven days. The app shows the current expiry under **设备 → 设置与帮助** (Devices → Settings & Help).

The optional [installation helper](安装或续签.command) checks for exactly one paired iPhone 17 Pro, the original `com.wxc.personal.FramePort` identifier and an existing matching development profile. It does not set up a new device. Use Xcode directly for other models, teams or identifiers.

From the `iOS` directory, run `./安装或续签.command --check` to inspect the match without installing. Running the script without `--check` builds and installs over the existing app. If Xcode reuses a profile, its expiry stays the same.

## Import and transfer

| Source | Steps |
| --- | --- |
| Files or card reader | Choose **导入照片 → 从文件或读卡器导入**. If Photos returns just the JPEG from a RAW + JPEG pair, select the NEF in Files. |
| Photos | Select up to 100 images per import in the system picker. |
| Built-in demo | Select **连接相机 → 没带相机？体验演示相机**. In **遥控** (Remote), tap **开启取景** to practice with the sample images. |
| Nikon Z50II | [Connect to the camera](../README.en.md#connect-a-camera), allow Local Network access and approve the Wi-Fi prompt. Use **扫描机身屏幕** to read the two lines on the camera, **从照片识别** to scan a photo or **手动填写** for manual entry. |

The default PTP/IP endpoint is `192.168.1.1:15740`. Xingchen opens separate command and event connections to the chosen address. The default `FRAMEPORT_HOTSPOT=YES` build requires [Hotspot Configuration](https://developer.apple.com/documentation/networkextension/nehotspotconfigurationmanager) and Access WiFi Information in the signing profile. For a free team or a profile without those capabilities, set `FRAMEPORT_HOTSPOT=NO` in Xcode, join the network in iOS Settings and return to Xingchen.

In both **相机相册** (Camera album) and **图库** (Library), tap a photo to open it, swipe to move between photos and double-tap or pinch to zoom. Tap **选择** (Select), then drag sideways across photos. Keep your finger down and move up or down to cover multiple rows. Hold at an edge to scroll. Drag back to undo part of the selection or start on a selected photo to deselect a range. Press and hold a photo to preview it while selecting.

The camera album loads more photos as you scroll. If the camera supports partial reads and the NEF contains suitable previews, Xingchen reads an embedded JPEG and requests a larger one on zoom. Downloading the original still gives you the NEF. Search and Select All apply to loaded photos. Tap **传入图库** to import the selection. Wi-Fi photo downloads are limited to 160 MiB per photo.

**边拍边传** (Auto transfer) listens for new photos and checks periodically for missed events. It starts with new RAW files only. You can switch to all photos or JPEG/HEIF. In **遥控**, a lock indicates a read-only control. Available settings depend on the camera mode.

### If a transfer stops

- Keep Xingchen in the foreground. Downloads take priority over thumbnails, live view and settings refreshes. Switching away stops remote control. The app can finish saving the current file only if iOS grants enough background time.
- After a Wi-Fi interruption, keep the app in the foreground. It waits for the network and retries with a time limit. It verifies the camera’s identity before resuming previously active and queued jobs. Manually paused jobs stay paused.
- For partial reads, each successful block advances the checkpoint. Blocks range from 1 to 8 MiB. Before resuming, the app verifies the file and compares up to 16 KiB before the checkpoint. Whole-file transfers and unverified checkpoints restart the current photo.
- If you reopen the app after it was closed, reconnect to the same camera and choose **继续** (Resume) or **重试** (Retry). The app never replays shutter, focus or settings changes during recovery.

Bluetooth is optional. It can discover devices, reconnect to the previous device and read standard information such as battery level when available. After an unexpected disconnect it can retry up to three times in 80 seconds while the app is in the foreground.

## Shooting, USB import and storage

- In **遥控** (Remote), use the live histogram, group timer and post-shot review. Tap-to-focus needs compatible camera controls and coordinates. The yellow box indicates where you tapped. Confirm focus on the camera.
- Choose **导入照片 → USB 直连相机** for a read-only import from a compatible camera in MTP/PTP mode. Allow access when prompted. You can also use a card reader.
- MOV, MP4 and M4V originals appear in **图库 → 视频**. Playback depends on the system decoder. For Wi-Fi, files need a known size below 4 GiB and the camera must allow partial reads for files over 160 MiB. Select **视频** explicitly for automatic video transfer.
- In **图库 → 空间与备份**, create a `.starbackup` archive or merge one into the library. Backups can contain location metadata and face masks. **Store them privately. They are unencrypted and can only be restored on the same platform.**

## Edit and export

- **RAW 显影** (RAW development) uses `CIRAWFilter`. Adjust white balance, exposure and the controls available for the file. **机内色彩** (Camera colors) uses the embedded preview, whose resolution depends on the file. Switching back restores your RAW settings. When the decoder only supports preview or original storage, only the original file can be exported.
- **滤镜** (Filters) includes 19 presets. Long-press a thumbnail to save a favorite. Import a 3D RGB `.cube` LUT under **我的** (My presets). Supported grids range from 2 to 65 points per axis with a 0–1 input range and a 16 MiB file limit. The Nikon Imaging Cloud shortcut opens a website. Xingchen does not import or write NP3 recipes.
- **一键优化** (Auto enhance) analyzes light, color and detected faces locally. Change the strength under **调节 → 自动优化** or tap **已优化** to turn it off while preserving manual edits. Sliders use a lightweight preview while moving and refresh at higher quality on release.
- **裁切 → 自由** (Crop → Free) lets you drag an edge or corner to resize and drag inside to reposition. Tap **完成裁切** to apply the selection.
- **水印 → Nikon 参数水印** (Watermark → Camera settings) adds a frame with the model and exposure details. Tap **字色与参数** to change the lettering and correct missing values for the current image. Batch watermarks use each photo’s own metadata.
- **图库** (Library) supports multiple selection, copying a color recipe, per-photo enhancement and undoing the last batch. Returning to the library retains edits. **保存与分享** (Save & Share) creates an export.

For a finished image with a frame, choose JPEG, HEIC or PNG. For 16-bit TIFF, turn off borders and watermarks and switch any NEF back to RAW development. **原文件** preserves every byte of the original, including any location metadata. You can save to Photos or Files, share through iOS, or explicitly upload to an existing HTTPS WebDAV folder.

## Smart Looks, masks and selection

- In **智能出片**, compare three suggestions or match a reference photo. Save a personal filter to preview or apply it to a batch without replacing existing manual edits. Share smart colors as JSON v1, or include professional color adjustments with v2. A `.cube` export contains the global transform at the current strength.
- Use **局部** for face, skin, people, sky or background adjustments. Refine the mask with a brush or use a gradient or radial mask. **专业** provides HSL, RGB curves, color grading and dehaze. Find perspective under **裁切**.
- In **图库 → 智能选片**, compare a burst and review sharpness, clipping and eye-state suggestions. Confirming updates the selection only. A friend can also send you filenames to match using **好友选片**.

## Tests

Choose a dedicated iPhone simulator in Xcode. In the Test navigator, run the suites relevant to your change. [CameraTests](FramePortTests/CameraTests.swift) and [LoopbackTests](FramePortTests/LoopbackTests.swift) exercise commands, busy responses, reconnects, interrupted batches and camera identity checks. The loopback tests can use synthetic data. [CameraWiFiTests](FramePortTests/CameraWiFiTests.swift) covers network setup and screen recognition. [CardImageTests](FramePortTests/CardImageTests.swift) covers preview selection.

To run the optional RAW checks, launch the app once and copy the three [sample files](../README.en.md#nef-test-files) into `Documents/FramePortFixtures/` in the app’s simulator data container. With only your test simulator booted, set `NEF_DIR` to the folder containing those files. Run this block from `iOS` with the default bundle identifier.

```sh
(
    set -eu
    : "${NEF_DIR:?Set NEF_DIR to the Z50II sample directory}"
    container=$(xcrun simctl get_app_container booted com.wxc.personal.FramePort data)
    target="$container/Documents/FramePortFixtures"
    mkdir -p "$target"
    cp "$NEF_DIR/DSC_0060_DX_Lossless.NEF" \
        "$NEF_DIR/DSC_0061_DX_HE_Star.NEF" \
        "$NEF_DIR/DSC_0062_DX_HE.NEF" "$target/"
)
```

[PhotoTests](FramePortTests/PhotoTests.swift) and [CameraMarkTests](FramePortTests/CameraMarkTests.swift) skip the sample-dependent cases when the files are absent. [EditorTests](FramePortTests/EditorTests.swift), [ColorTests](FramePortTests/ColorTests.swift) and [LibraryTests](FramePortTests/LibraryTests.swift) cover previews, grading and persistence. The save-to-Photos case in [WalkthroughTests](FramePortUITests/WalkthroughTests.swift) writes a sample to the simulator’s Photos library and requires permission.

[Project license](../LICENSE) · [Fonts and third-party notices](../THIRD_PARTY_NOTICES.en.md)
