# Third-party software and assets

[简体中文](THIRD_PARTY_NOTICES.md) · **English** · [Project overview](README.en.md)

The root [MITNC-1.0 license](LICENSE) applies to the original work the project is entitled to license. Third-party materials retain their own copyright notices and licenses. The exclusions in the root license do not apply to those materials.

## LibRaw

The Android RAW developer uses [LibRaw revision a8f6488](https://github.com/LibRaw/LibRaw/tree/a8f6488f4403ea3bd8d7ec6b16e904b2e82b89b3) under its CDDL 1.0 option. The repository includes the [upstream source archive](Android/app/src/main/cpp/third_party/libraw-a8f6488.tar.gz), [copyright and third-party notices](Android/app/src/main/assets/licenses/COPYRIGHT) and [CDDL 1.0 text](Android/app/src/main/assets/licenses/LICENSE.CDDL). The [CMake configuration](Android/app/src/main/cpp/CMakeLists.txt) verifies the archive before extraction and compilation. The archive includes the upstream licensing files.

## MediaPipe and LiteRT

Xingchen uses Google MediaPipe models on the device for person segmentation, face detection or facial landmarks. The iOS project includes converted Core ML models with [sources, conversion notes and the Apache 2.0 license](iOS/FramePort/Resources/PersonMatteLicense.txt). Android bundles [MediaPipe models](Android/app/src/main/assets/licenses/MediaPipe.txt) and the [LiteRT 1.4.0 runtime and API](Android/app/libs) with [license text and notices](Android/app/src/main/assets/licenses/LiteRT.txt).

## Fonts

The watermark fonts come from [Google Fonts](https://github.com/google/fonts). Both the [iOS font directory](iOS/FramePort/Resources/Fonts) and the [Android font directory](Android/app/src/main/assets/fonts) contain the fonts and their SIL Open Font License notices.

| Typeface | License and copyright |
| --- | --- |
| Audiowide | [OFL](iOS/FramePort/Resources/Fonts/audiowide-OFL.txt) |
| Bebas Neue | [OFL](iOS/FramePort/Resources/Fonts/bebasneue-OFL.txt) |
| DM Serif Display | [OFL](iOS/FramePort/Resources/Fonts/dmserifdisplay-OFL.txt) |
| Itim | [OFL](iOS/FramePort/Resources/Fonts/itim-OFL.txt) |
| Kalam (Regular and Bold) | [OFL](iOS/FramePort/Resources/Fonts/kalam-OFL.txt) |
| Pacifico | [OFL](iOS/FramePort/Resources/Fonts/pacifico-OFL.txt) |
| Space Mono | [OFL](iOS/FramePort/Resources/Fonts/spacemono-OFL.txt) |
| VT323 | [OFL](iOS/FramePort/Resources/Fonts/vt323-OFL.txt) |

## Images, test files and trademarks

The camera illustration and four sample photos are generated images. The screenshots show the app running in simulators with built-in samples and example settings.

The RAW tests use CC0 samples from [Himura2la/z50_2-raws](https://github.com/Himura2la/z50_2-raws). Download the [NEF test files](README.en.md#nef-test-files) separately if you want to run the sample-dependent tests.

Nikon, NIKKOR, SnapBridge and their associated marks belong to their respective owners. The project license does not grant trademark rights.
