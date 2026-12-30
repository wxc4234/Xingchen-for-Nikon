# 星辰 · 尼康传图与 NEF 修图 | Xingchen for Nikon

**简体中文** · [English](README.en.md)

Wireless photo transfer and NEF editing for the Nikon Z50II on iOS and Android.

星辰是一款面向尼康 Z50II 的原生摄影助手。通过 Wi-Fi 批量传图，或从读卡器导入 RAW 原片，在手机上显影、调色并添加拍摄参数水印。照片和编辑记录保存在本机，无需注册或自建服务。

**[版本说明](https://github.com/wxc4234/Xingchen-for-Nikon/releases/tag/v1.4.0)**　[iOS 1.4.0 安装指南](iOS/README.md#安装更新与续签) · [下载 Android 1.2.0 APK](https://github.com/wxc4234/Xingchen-for-Nikon/releases/download/v1.4.0/Xingchen-1.2.0.apk)

[快速体验](#快速体验) · [iOS 开发说明](iOS/README.md) · [Android 开发说明](Android/README.md) · [许可范围](#许可范围)

<p align="center">
    <img src="docs/images/devices.png" width="30%" alt="Android 设备首页与四张调色样片">
    <img src="docs/images/remote.png" width="30%" alt="Android 演示相机的遥控与取景界面">
    <img src="docs/images/watermark.png" width="30%" alt="iOS 编辑器中的海风样片和手记参数水印">
</p>

<p align="center"><sub>模拟器截图 · 设备首页、演示遥控、参数水印。照片和拍摄参数为内置示例。</sub></p>

## 快速体验

1. 打开「设备」，点「海风」样片。选择「海盐」滤镜，左右拖动强度，按住图片对比原图。
2. 点「水印 → Nikon 参数水印」，选择「手记」字体和 4∶3 画幅。点「保存与分享」导出一份带虚化背景的成片。
3. 想试试批量选片和遥控，点「连接相机 → 体验演示相机」。想处理自己的 NEF，点「导入照片」，从文件或读卡器多选原片。

## 试试智能出片

打开「海风」样片，点「智能出片」预览三种推荐。换到「参考图」，选一张喜欢的照片，调节匹配强度和肤色保护。按住预览看变化，满意后点「应用」。取消会保留进入面板前的调整。

想让同一组照片色调一致，可以把效果存为个人滤镜，再从「图库 → 选择 → 调色」批量预览。iOS 与 Android 可交换 JSON 调色配方。配方里不含照片和人脸数据。

## 拍摄、传输与编辑

| 任务 | 功能 |
| --- | --- |
| 从相机选片 | Wi-Fi 直连或同一路由器连接，滚动自动加载、放大检查对焦、跨行滑选、批量传图、边拍边传。支持分段读取的机身可以校验断点后续传。 |
| 遥控拍摄 | 取景直方图、合影倒计时和拍后回看。点按对焦、快门及参数控制取决于机身能力。 |
| 处理 NEF | 在 RAW 显影和内嵌的机内预览之间切换。iOS 使用 Core Image，Android 使用 LibRaw。支持导出原件与 16 位 TIFF，具体限制见各平台说明。 |
| 本地修图 | 19 款滤镜、导入三维 `.cube`、可撤销的一键优化、滑动预览、自由裁切和批量调整。 |
| 局部与专业调色 | 提亮面部、选择人物或天空、用画笔修正选区。可调 HSL、RGB 曲线、色彩分级和透视，也能修复小污点。 |
| 连拍选片 | 按清晰度、曝光和眼部状态比较相似照片。确认后只更新勾选，也能按好友发来的文件名清单选片。 |
| 管理原件 | 通过 USB 导入照片和视频，在「空间与备份」查看占用、备份并恢复图库。备份未加密，仅限同平台恢复。 |
| 输出成片 | 从每张照片读取机型、焦距、光圈、快门和 ISO，搭配 9 款字体和 6 种字色。可导出 JPEG、PNG 或主动分享到其他应用。 |

### 第一次连接

1. Z50II 的 C 固件 1.10 起，可在「网络菜单 → 连接至智能设备 → Wi-Fi 连接（AP mode）→ [Wi-Fi 始终开启](https://onlinemanual.nikonimglib.com/z50II/zh-cn/80-06.html)」选 ON。若待机后热点消失，半按快门唤醒机身。
2. 打开「设备 → 连接相机」。iOS 点「扫描机身屏幕」识别网络名和密码，核对后点「连接并记住」。Android 点「加入并记住相机 Wi-Fi」填入机身显示的信息。按系统提示允许加入，以后可点「一键连接」。
3. 家里有路由器时，也可以让相机和手机接入同一 Wi-Fi，在「路由器 STA」里填机身显示的局域网 IPv4 地址。

相机相册与图库都可以轻点看大图、左右切换、双击或捏合放大。点「选择」后横向划过照片，保持按住再上下移动可跨行选片。停在上沿或下沿会自动滚动。沿原路划回会恢复划过前的选择，从已选照片起划可批量取消。

相机相册接近底部时会自动加载下一页。机身支持分段读取且 NEF 含有对应预览时，先读取内嵌 JPEG，放大时再取高清版本。下载的原件仍是 NEF。

批量传原片时请保持前台。蓝牙用于发现、重连和读取公开的设备信息，不支持通过蓝牙传原片、唤醒热点或完成 SnapBridge 专有配对。

**验证范围**　已使用 [Z50II 公开样本](https://github.com/Himura2la/z50_2-raws) 验证无损压缩、高效率★、高效率 NEF，并通过本地模拟相机测试忙碌重试、传输中断、恢复后原件一致性与换机拦截。USB 授权、触控对焦和长时间传输还需要在对应机身及固件上验证。

## 从源码运行

```sh
git clone https://github.com/wxc4234/Xingchen-for-Nikon.git
cd Xingchen-for-Nikon
```

### iOS 17 及以上

用 Xcode 打开 [iOS/FramePort.xcodeproj](iOS/FramePort.xcodeproj)，选中 `FramePort` 方案与 iPhone 模拟器后运行。首次安装到自己的手机时，请在 Signing & Capabilities 选择自己的团队，并设置可用的独立 Bundle ID。已有安装如果要保留图库，请沿用原标识和签名团队。

[安装或续签脚本](iOS/安装或续签.command) 只适配原项目的 Bundle ID、iPhone 17 Pro 和已有匹配的开发签名配置，其他设备或自定义标识请直接用 Xcode 运行。详见 [iOS 构建、签名与测试](iOS/README.md)。

### Android 10 及以上

通过 Android Studio 打开 [Android](Android) 目录，或按 [Android 环境说明](Android/README.md#构建) 准备好 JDK 17、Android SDK 36、Build Tools、NDK、CMake 和 Python 后，在仓库根目录执行以下命令。

```sh
cd Android
python3 tools/build.py
```

脚本在 `Android/build/direct/` 生成 APK。首次执行会在 `Android/.local/` 创建本地签名，请私下备份并沿用，切勿提交。可在 `Android/` 运行 `python3 tools/check_ptp.py` 验证传输流程，无需机身或私人照片。

## 反馈问题

请在 [Issues](https://github.com/wxc4234/Xingchen-for-Nikon/issues) 中提供平台、系统版本、机型与固件、照片格式和复现步骤。遇到断线时请说明选片数量、在哪一步断开、能否恢复。请隐藏机身序列号、设备标识、热点名称、密码和照片定位信息。

## 许可范围

本项目自有代码与文档按 [MIT + NO CLAUDE License（MITNC-1.0）](LICENSE) 公开。第 2 条排除 Anthropic、关联实体及代表其行事的人员和为其利益运行的相关系统。独立使用者为自身的非 Anthropic 用途仍可选择工具。完整许可与限制以 [LICENSE](LICENSE) 为准。

该许可证属于有条件公开源码（source-available），不符合 [OSI 开源定义第 5 条](https://opensource.org/osd)。[LibRaw、字体及其他第三方材料](THIRD_PARTY_NOTICES.md) 保留各自许可。

星辰是独立开发的摄影工具，与 Nikon Corporation 无隶属或背书关系。
