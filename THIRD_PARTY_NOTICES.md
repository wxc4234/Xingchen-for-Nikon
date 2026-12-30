# 第三方组件与素材

**简体中文** · [English](THIRD_PARTY_NOTICES.en.md) · [项目首页](README.md)

仓库根目录的 [MITNC-1.0](LICENSE) 仅适用于本项目有权授权的原创部分。下列材料保留原有版权声明及许可，项目的排除条款不适用于这些第三方材料。

## LibRaw

Android 的 RAW 显影使用 [LibRaw a8f6488](https://github.com/LibRaw/LibRaw/tree/a8f6488f4403ea3bd8d7ec6b16e904b2e82b89b3)，采用其提供的 CDDL 1.0 选项。随附[完整上游源码归档](Android/app/src/main/cpp/third_party/libraw-a8f6488.tar.gz)、[版权与第三方声明](Android/app/src/main/assets/licenses/COPYRIGHT)和 [CDDL 1.0 正文](Android/app/src/main/assets/licenses/LICENSE.CDDL)。构建过程在 [CMakeLists.txt](Android/app/src/main/cpp/CMakeLists.txt) 中校验归档后解压编译。归档内的其他许可与声明一并保留。

## MediaPipe 与 LiteRT

星辰使用 Google MediaPipe 模型在本机完成人物分割、人脸检测或五官定位。iOS 随附转换后的 Core ML 模型，详见[模型来源、转换记录与 Apache 2.0 许可](iOS/FramePort/Resources/PersonMatteLicense.txt)。Android 随附 [MediaPipe 模型及来源](Android/app/src/main/assets/licenses/MediaPipe.txt) 和 [LiteRT 1.4.0 运行库与 API](Android/app/libs)，随包保留[许可与声明](Android/app/src/main/assets/licenses/LiteRT.txt)。

## 字体

iOS 和 Android 的水印字体来自 [Google Fonts](https://github.com/google/fonts)，随字体分发相应的 SIL Open Font License 和版权声明。两端各自包含一份，见 [iOS 字体目录](iOS/FramePort/Resources/Fonts)与 [Android 字体目录](Android/app/src/main/assets/fonts)。

| 字体 | 许可及声明 |
| --- | --- |
| Audiowide | [OFL](iOS/FramePort/Resources/Fonts/audiowide-OFL.txt) |
| Bebas Neue | [OFL](iOS/FramePort/Resources/Fonts/bebasneue-OFL.txt) |
| DM Serif Display | [OFL](iOS/FramePort/Resources/Fonts/dmserifdisplay-OFL.txt) |
| Itim | [OFL](iOS/FramePort/Resources/Fonts/itim-OFL.txt) |
| Kalam（Regular、Bold） | [OFL](iOS/FramePort/Resources/Fonts/kalam-OFL.txt) |
| Pacifico | [OFL](iOS/FramePort/Resources/Fonts/pacifico-OFL.txt) |
| Space Mono | [OFL](iOS/FramePort/Resources/Fonts/spacemono-OFL.txt) |
| VT323 | [OFL](iOS/FramePort/Resources/Fonts/vt323-OFL.txt) |

## 图像、测试样本和商标

机身示意图和四张内置样片为生成素材。首页截图取自运行在模拟器中的星辰，使用内置样片与示例参数。Nikon、NIKKOR、SnapBridge 等名称和标识属于各自权利人，项目许可不授予商标使用权。

RAW 测试使用 [Himura2la/z50_2-raws](https://github.com/Himura2la/z50_2-raws) 提供的 CC0 样本。原始 NEF 未随本仓库分发，可按各平台说明自行准备。
