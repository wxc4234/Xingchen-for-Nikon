# Xingchen for Nikon · Photo transfer and NEF editing

[简体中文](README.md) · **English**

Xingchen (星辰) is a native iOS and Android app for the Nikon Z50II. Browse photos on your camera over Wi-Fi, develop Nikon RAW files (NEF) and add shooting settings to the finished image. Originals and edits stay on your phone. You can work offline without an account or a server.

**[Release notes](https://github.com/wxc4234/Xingchen-for-Nikon/releases/tag/v1.4.0)** · [Build iOS 1.4.0](iOS/README.en.md#run-in-xcode) · [Download Android 1.2.0 APK](https://github.com/wxc4234/Xingchen-for-Nikon/releases/download/v1.4.0/Xingchen-1.2.0.apk)

[Try the demo](#try-the-demo) · [Connect a camera](#connect-a-camera) · [Build for iOS](iOS/README.en.md) · [Build for Android](Android/README.en.md) · [License](#license)

<p align="center">
    <img src="docs/images/devices.png" width="30%" alt="Android home screen with a Nikon Z50II and four sample photos">
    <img src="docs/images/remote.png" width="30%" alt="Android demo camera with a live view grid and exposure controls">
    <img src="docs/images/watermark.png" width="30%" alt="iOS editor showing a coastal photo on a blurred background with exposure settings below">
</p>

<p align="center"><sub>Simulator screenshots showing the home screen, demo remote and camera settings watermark. The photos and settings are built-in examples.</sub></p>

## Try the demo

The app interface is in Simplified Chinese. Chinese labels below match the controls on screen.

1. Open **Devices (设备)** and tap the coastal railway photo **海风**. Under **Filters (滤镜)**, try **Sea Salt (海盐)**. Drag the strength slider and hold the photo to compare it with the original.
2. Open **Watermark (水印)** and tap **Nikon 参数水印**. Choose the handwritten style **手记** and a 4:3 frame. Tap **Save & Share (保存与分享)** to export a copy.
3. To practice selecting and downloading photos, go back to **Devices**, tap **Connect camera (连接相机)** and choose **体验演示相机** (Demo camera). Open **Camera album (相机相册)** or **Remote (遥控)**. The demo uses sample JPEGs and never fires a real shutter.

Have your own NEF files? Tap **Import photos (导入照片)** and look for **文件或读卡器** (Files or card reader).

## Connect a camera

1. Close other apps using the camera. In the Z50II network menu, choose **Connect to smart device → Wi-Fi connection (AP mode)**. On C firmware 1.10 or later, turn on [Wi-Fi always on](https://onlinemanual.nikonimglib.com/z50II/en/80-06.html). Half-press the shutter button to wake a sleeping camera.
2. Open **连接相机** (Connect camera). On iOS, tap **扫描机身屏幕** to scan the network name and password, check both fields and tap **连接并记住**. On Android, choose **加入并记住相机 Wi-Fi** and enter the details. Approve the system prompt. Next time, tap **一键连接**.
3. Alternatively, follow [Nikon’s STA instructions](https://onlinemanual.nikonimglib.com/z50II/en/24-02.html) to join both devices to the same router. Choose **路由器 STA** in Xingchen and enter the camera’s local IPv4 address.
4. In both **相机相册** (Camera album) and **图库** (Library), tap a photo to open it, swipe to move between photos and double-tap or pinch to zoom. Tap **选择** (Select), then drag sideways across photos. Keep your finger down and move up or down to cover multiple rows. Hold at an edge to scroll. Drag back to undo part of the selection or start on a selected photo to deselect a range.

The camera album loads more photos as you scroll. If the camera supports partial reads and the NEF contains suitable previews, Xingchen reads an embedded JPEG and requests a larger one on zoom. Downloading the original still gives you the NEF. Tap **传入图库** on iOS or **下载** on Android to import the selected files. Keep the app in the foreground until the transfer finishes.

Wi-Fi carries files and remote commands over PTP/IP. Bluetooth is optional and supports discovery, reconnection and reading public device information where available. Xingchen cannot transfer photos over Bluetooth, turn on the camera hotspot or perform proprietary SnapBridge pairing. If the camera refuses a session, use a card reader.

## Try Smart Looks

Open the **海风** sample and tap **智能出片** to compare three suggestions. Under **参考图**, choose another photo, adjust the match strength and preview skin tone protection. Hold the image to compare, then tap **应用** to apply the result. Cancel keeps the edits you made before opening the panel.

Save a look as a personal filter to preview it on a selection in **图库 → 选择 → 调色**. You can exchange JSON color recipes between iOS and Android without sharing the photos or facial data.

## Work with your photos

| Goal | What to use |
| --- | --- |
| Keep shooting while you import | Enable **边拍边传** to receive new photos. The default is RAW only. On cameras that allow partial reads, the app checks the camera and file before resuming a transfer. |
| Control the camera | **遥控** exposes the controls available in the current camera mode, including live view, focus, shutter release, ISO, aperture and white balance. |
| Choose a RAW rendering | Use **RAW 显影** for exposure and white balance or **机内色彩** for the embedded camera preview. iOS uses Core Image and Android uses LibRaw. |
| Edit a set | Choose from 19 filters, import a 3D `.cube` LUT, crop freely or apply edits in batches. Tap **一键优化** to enhance a photo and **已优化** to turn off only the automatic adjustments. |
| Refine a photo | Brighten a face, select a person or sky, brush over edges and adjust HSL, RGB curves, color grading or perspective. |
| Choose a frame | Compare similar shots by sharpness, exposure and eye state. Confirm the selection yourself or match a list of filenames from a friend. |
| Manage originals | Import photos and videos over USB, review storage and create a local backup. Backups are unencrypted and restore on the same platform only. |
| Add shooting details | The watermark reads each photo’s camera model, focal length, aperture, shutter speed and ISO. Pick from nine type styles and six text colors. |
| Export | Share a JPEG or PNG, keep an unchanged original or export a 16-bit TIFF for further editing. See the platform guides for differences. |

## Build from source

```sh
git clone https://github.com/wxc4234/Xingchen-for-Nikon.git
cd Xingchen-for-Nikon
```

| Platform | Quick start | Guide |
| --- | --- | --- |
| iOS 17 or later | Open [FramePort.xcodeproj](iOS/FramePort.xcodeproj) in Xcode. Select the `FramePort` scheme and an iPhone simulator, then run. | [Signing, import and tests](iOS/README.en.md) |
| Android 10 or later | Open [Android](Android) in Android Studio or run `python3 tools/build.py` from that directory with the required SDK tools installed. | [SDK setup, APK signing and tests](Android/README.en.md) |

The iOS and Android libraries are independent. Exporting an original preserves its metadata, including any location information.

## What has been tested

Both apps have processed [public Z50II NEF samples](https://github.com/Himura2la/z50_2-raws) in all three compression modes. Local camera simulations cover busy responses, interrupted batches, byte-for-byte file recovery and refusing to resume on a different camera. USB access, tap-to-focus and sustained transfers still need testing on each camera and firmware combination.

### NEF test files

Download the original files from the [Z50II sample repository](https://github.com/Himura2la/z50_2-raws). If you use Git LFS, make sure each download contains the full image. Both platform test suites look for the same filenames.

| [RAW compression](https://onlinemanual.nikonimglib.com/z50II/en/09-03-08.html) | Filename |
| --- | --- |
| Lossless | `DSC_0060_DX_Lossless.NEF` |
| High efficiency ★ | `DSC_0061_DX_HE_Star.NEF` |
| High efficiency | `DSC_0062_DX_HE.NEF` |

The [iOS tests](iOS/README.en.md#tests) and [Android tests](Android/README.en.md#tests) explain where to put the samples.

## Report an issue

When [reporting an issue](https://github.com/wxc4234/Xingchen-for-Nikon/issues), include your phone OS, camera model and firmware, file format, steps and any error message. For interrupted transfers, include the batch size and where the queue stopped. Remove serial numbers, device IDs, network names, credentials and photo locations.

## License

The project’s own code and documentation use the [MIT + NO CLAUDE License (MITNC-1.0)](LICENSE). Section 2 excludes Anthropic, its affiliates, people acting on their behalf and covered systems operating for their benefit. Independent users can choose their tools for their own non-Anthropic purposes. See the license for the full terms.

This is a source-available license. It falls outside [section 5 of the Open Source Definition](https://opensource.org/osd). [LibRaw, fonts and other third-party materials](THIRD_PARTY_NOTICES.en.md) retain their own licenses.

Xingchen is an independent project. Nikon Corporation does not sponsor or endorse it.
