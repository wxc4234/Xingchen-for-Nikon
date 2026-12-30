# 星辰 · 尼康传图与修图助手（Android）

**简体中文** · [English](README.en.md) · [项目首页](../README.md)

面向尼康 Z50II 的个人选片与修图工具。安装包版本为 1.1.0，包名为 `com.wxc.xingchen`，最低 Android 10。通用包包含 arm64-v8a、armeabi-v7a 和 x86_64。安卓安装包独立签名，不依赖 Apple 开发者账号或 Mac 续签。iOS 与 Android 的图库和编辑历史各自存放在本机。

## 快速使用

1. 安装 APK 后打开「星辰」。可以点首页的四张内置样片直接体验修图，或用「连接相机 → 体验演示相机」练习相册和遥控。演示照片与参数都标为样例。
2. 用读卡器导入 NEF 时，点「导入照片 → 文件或读卡器」，可多选。也可以从系统文件或相册把图片分享给星辰。图库按原文件内容去重，手动导入支持单个文件不超过 180 MiB，每次最多 150 张。
3. 请先关闭占用机身的其他应用。Z50II 的 C 固件 1.10 起，可在「网络菜单 → 连接至智能设备 → Wi-Fi 连接（AP mode）→ [Wi-Fi 始终开启](https://onlinemanual.nikonimglib.com/z50II/zh-cn/80-06.html)」选 ON。若待机后热点消失，半按快门唤醒机身。在星辰点「连接相机 → 加入并记住相机 Wi-Fi」，输入机身显示的名称和密码，允许系统连接。首次成功后可点「一键连接」。也可以在「路由器 STA」填入同一网络中的相机 IPv4 地址。
4. 相机相册与图库都可以轻点看大图、左右切换、双击或捏合放大。点「选择」后横向划过照片，保持按住再上下移动可跨行选片。停在上沿或下沿会自动滚动。沿原路划回会恢复划过前的选择，从已选照片起划可批量取消。相机相册接近底部时会自动加载下一页。机身支持分段读取且 NEF 含有对应预览时，先读取内嵌 JPEG，放大时再取高清版本。下载的原件仍是 NEF。全选只针对已加载的照片。点「下载」查看队列。批量传图请保持前台，可暂停、继续、移除暂停或失败的任务、清理已完成记录。
5. 「边拍边传」默认只收开启后新增的 RAW，可改为全部或 JPEG / HEIF。遥控页显示机身实际公布的拍摄参数，可调项带箭头，锁定项只读。取景、对焦、定时与快门取决于机身模式。
6. 在图库里轻点一张照片打开大图，再点「编辑照片」。调整会保留在星辰本地，按住可对比原图。点「保存与分享」导出副本。导出和分享原件会保留文件本身的全部信息，可能含定位。卸载、清除应用数据前请备份要保留的原片和成片。

## 传输和恢复

- 原片与遥控使用 Wi-Fi 上的 PTP/IP。两个通道分别负责串行命令和事件，连接绑定到 Wi-Fi 网络。低功耗蓝牙负责发现、重新连接上次设备、读取机身公开的标准型号和电量。没有实现尼康专有配对、蓝牙唤醒热点和纯蓝牙传照片。使用 Wi-Fi 无需先配蓝牙。
- 只连用户输入的局域网 IPv4，不扫描网段。若机身模式要求官方配对且未开放会话，请改用读卡器，或通过官方软件先把原件存到手机。
- 单张相机照片上限 160 MiB。传输按响应速度在 1–8 MiB 间调整分段，逐块写盘。原件优先于相册分页、取景刷新和参数查询。明确收到机身忙时只退避重试只读操作，不会自动重发快门、对焦或参数写入。
- 意外失联时，星辰会在前台等待网络恢复并在有限次数内尝试重连，核对机型及机身标识后才恢复活动队列。分段续传还会核对存储位置、句柄、文件名、日期、长度与断点前最多 16 KiB 的内容。无法确认时从头传该张，换机后保留暂停任务。只支持整张读取的机身需从头传当前照片。
- 前台传图防止自动休眠，退到后台会停止遥控并在当前读取完成后暂停分段传输，返回后继续。进程被系统关闭后，重新进入会保留未完成的实机列表，连接原相机后点「继续 / 重试」。主动断开会停止重连。已连通的蓝牙意外断开时，前台在 80 秒内最多重试 3 次。
- 蓝牙扫描按需请求权限。Android 12 及以上使用附近设备权限，Android 10–11 的系统扫描需要位置权限和系统定位开关。没有外部图库全盘读取权限，导入由系统选择器提供。

## 修图与导出

- Z50II 的无损压缩、高效率★、高效率 NEF 可用「RAW 显影」调曝光、色温、色调、降噪和高光恢复。「机内色彩」读取文件内嵌的 JPEG。两者保留原始 NEF。拖动 RAW 滑杆时先用轻量预览显示变化，松手重新显影。不支持显影的机型与格式可尝试内嵌预览或导出原件。
- 19 款内置调色预设、17 个手动调节项目、可撤销的逐张自动优化。可在「滤镜 → 我的」导入 2–65 阶、输入范围 0–1、25 MiB 以内的三维 `.cube`。尼康云创入口打开官网，未接入私有配方库。
- 自由裁切可拖角、边和框内，支持固定比例、旋转、翻转与水平校正。「水印 → Nikon 参数水印」从本张照片读取型号、焦距、光圈、快门和 ISO，支持虚化底图、白底、黑底、简洁参数、文字签名、9 种字体与 6 种字色。可以手动修正字段和调整比例。
- 图库支持收藏、星标、筛选、搜索、分组、批量调色、批量加水印、撤销上次批量调整与导出。不会把 A 照片的手填机型、参数、裁切或 RAW 显影设置粘贴到 B 照片。
- JPEG 和 PNG 保存在「相册 / 星辰」。JPEG 可选择写入必要的拍摄参数和日期，不复制 GPS。原件和 16 位 RGB TIFF 保存在「下载 / 星辰」。TIFF 仅应用 RAW 面板的显影设置，完整保留画幅。JPEG 或 PNG 可带裁切、滤镜、边框及水印。水印画布有约 3500 万像素的上限，大图导出失败时可减小长边。
- 支持系统分享和按次上传到指定的 HTTPS WebDAV 目录。只有选择上传并确认后才会发送，上传请求禁止重定向并要求服务器不要覆盖已有文件。账户密码不会保存到应用设置。真实外部 WebDAV 服务未验证。

## 构建

项目可作为独立 Android Gradle 工程打开。已验证的通用包由 [tools/build.py](tools/build.py) 直接构建。使用 JDK 17、Python 3.10 及以上、Android SDK Platform 36、Build Tools 36.0.0、NDK 28.2.13676358 和 CMake 3.22.1（含 Ninja）。设置 `ANDROID_HOME` 并让当前终端能找到 JDK，随后在项目根目录运行以下命令。

```bash
python3 tools/build.py
```

输出为 `build/direct/Xingchen-1.1.0.apk`。脚本会检查第三方源码归档，构建本地库，执行 16 KiB 对齐、签名和校验。只验证单一架构时可加 `--abi arm64-v8a`。Gradle 调试包使用独立后缀 `.dev`。

首次构建会在 `.local/` 生成本机签名文件。请把 `xingchen.p12` 及 `password` 一起私下备份，覆盖升级需要同一个签名。密钥和密码不会打进 APK 或源码压缩包。若只拿到源码压缩包，首次重新构建会创建新的签名，无法直接覆盖已安装的发布包。不要为解决签名问题贸然卸载。

## 验证

- [tools/check_ptp.py](tools/check_ptp.py) 在回环地址启动临时相机，直接编译和运行应用的 Java 传输代码。运行 `python3 tools/check_ptp.py` 可用合成字节测试。加上原片目录参数则逐字节校验三张 NEF。覆盖握手、忙碌、快门只发一次、暂停、断点尾部错误、半包断网、换机拒绝、整张和分段回退。
- [tools/camera_fixture.py](tools/camera_fixture.py) 仅监听 Mac 本机。使用 `python3 tools/camera_fixture.py 原片目录` 后，标准安卓模拟器可把相机地址设为 `10.0.2.2`。测试服务只提供指定样本，可选 `--images 预览目录` 提供同名的 `文件名.NEF-embedded.jpg`。停止服务使用 Ctrl+C。不要在实体手机里填此测试地址。
- 样本取自 [Z50II CC0 测试文件](https://github.com/Himura2la/z50_2-raws)，需使用实际二进制文件 `DSC_0060_DX_Lossless.NEF`、`DSC_0061_DX_HE_Star.NEF`、`DSC_0062_DX_HE.NEF`。它们未包含在应用和源码包内。
- [QualityCheck](app/src/androidTest/java/com/wxc/xingchen/QualityCheck.java) 在安卓系统中验证三种显影、原件校验、16 位 TIFF、调色、可逆优化、自由裁切及 9 套水印字形。仅在独立测试模拟器执行，会向该模拟器的星辰图库写入公开样片。把下方环境变量设为测试模拟器序列号及原片目录后运行。

```bash
python3 tools/check_android.py
adb -s "$ANDROID_SERIAL" install -r build/direct/Xingchen-1.1.0.apk
adb -s "$ANDROID_SERIAL" install -r build/direct/qa/signed.apk
adb -s "$ANDROID_SERIAL" shell mkdir -p /sdcard/Android/data/com.wxc.xingchen/files/fixtures
adb -s "$ANDROID_SERIAL" push "$NEF_DIR"/*.NEF /sdcard/Android/data/com.wxc.xingchen/files/fixtures/
adb -s "$ANDROID_SERIAL" shell am instrument -w com.wxc.xingchen.qa/com.wxc.xingchen.QualityCheck
```

检查输出末行是否为 `PASS`。上述检查已在 Android 16 ARM64 模拟器上使用公开 Z50II 样本和本机模拟相机完成。

## 第三方与素材

RAW 显影使用 [LibRaw 源码快照 a8f6488](https://github.com/LibRaw/LibRaw/tree/a8f6488f4403ea3bd8d7ec6b16e904b2e82b89b3)，采用 CDDL 1.0。对应源码包含在 [third_party](app/src/main/cpp/third_party) 下的完整归档，版权及许可位于 [licenses](app/src/main/assets/licenses)。水印使用 [Google Fonts](https://github.com/google/fonts) 的开源字体，各 SIL OFL 许可随 [fonts](app/src/main/assets/fonts) 一起提供。可在「设置与帮助 → 开源许可与说明」中离线查阅。机身示意图及四张演示图沿用星辰 iOS 的生成素材。星辰是个人开发的独立工具。
