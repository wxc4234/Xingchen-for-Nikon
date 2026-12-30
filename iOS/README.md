# 星辰 · 尼康传图与修图助手（iOS）

**简体中文** · [English](README.en.md) · [项目首页](../README.md)

给 iPhone 使用的中文原生相机助手，面向 Nikon Z50II。主界面、图库、调色和分享都在手机内完成。无需注册或自建后端。工程名和应用标识保持稳定，桌面名称为「星辰」。

[iOS 1.4.0（构建 9）](https://github.com/wxc4234/Xingchen-for-Nikon/releases/tag/v1.4.0) 支持 iOS 17 及以上。首次安装请使用自己的 Apple 开发团队在 Xcode 中签名。

## 先试一遍

1. **修第一张照片**　在「设备」页轻点金山、逆光、海风或夜行，选一个滤镜，点「一键优化」。按住图片看原图，双击或点放大按钮检查对焦。滑动调节栏能看到更多项目，点击数值恢复该项默认值。
2. **用自己的 NEF**　点「导入照片 → 从文件或读卡器导入」。也可在 iOS「文件」中用星辰打开照片。如果「系统照片」只交给应用配对的 JPEG，请从「文件」选择 NEF 原件。系统照片选择器每次最多选 100 张。
3. **批量出片**　调好第一张后从右上角「更多」复制配方，返回「图库」，点「选择」后横向滑动多选。「调色」里可粘贴配方、逐张优化或统一滤镜。默认保留各自的 RAW 参数、构图、边框与水印。图库支持撤销最近一批调整。需要长期复用颜色时保存为预设，复制的临时配方在本次运行内有效。
4. **导出**　返回图库会保留编辑记录。「保存与分享」才会生成成片。原文件逐字节保留，可能包含定位。JPEG、HEIC、PNG 用于分享，16 位 TIFF 用于进一步处理，导出 TIFF 前请关闭边框和水印。可使用系统照片、隔空投送或「存储到文件」。另可明确指定已有的 HTTPS WebDAV 文件夹，核对目标后上传。上传不是自动执行的。
5. **不带相机练习**　「连接相机 → 体验演示相机」后去相机相册选片，或在遥控页点「开启取景」，改 ISO 再拍一张。此模式只处理内置演示 JPEG，不操作机身。点设备卡片的 Wi‑Fi 图标可以断开。

## 看照片挑效果

**想要虚化背景的尼康参数水印**　打开一张竖片，点「水印 → Nikon 参数水印 → 4:3」。主图完整放在横向虚化背景上，下方两行分别显示机型和拍摄参数。日常发竖图试 3:4，竖屏全屏看图试 9:16。还可选自动、1:1 和 16:9。开启后横滑字体栏选择经典、手记、杂志、胶片、奶酪、竞速、像素、星轨或夏日。点「字色与参数」更改字号、颜色、虚化程度，补填缺失参数或清空某一项隐藏它。字号旁的百分比可恢复 100%。再点亮起的水印按钮即可关闭。文字签名和日期可独立开关。

相机名、焦距、光圈、快门和 ISO 来自本张照片的拍摄信息。手填内容只用于该张成片，内置样片标注为示例参数。多选照片后点「水印」，逐张匹配参数，跳过缺少信息或无法显影的照片。原文件不加水印。带参数水印的 JPEG、HEIC、PNG 画布长边最多 8192 像素，总计约 4000 万像素以内，选择较小尺寸时按所选长边限制。

**选滤镜**　在「常用、人像、日常、风景、夜景、胶片」中选择 19 款新滤镜。试拍人像先选「奶油」或「蜜桃」，海边试「海盐」，灯光街景试「灯火」。左右拖动调强度，轻点数值恢复建议值。长按缩略图可以收藏或按完整强度应用。收藏同步到单张和批量编辑的「常用」和「我的」。之前的滤镜放在「旧版」中，已存配方仍可使用。

**一键优化**　在手机上分析原图的亮度分布、高光占比、色彩和可检测到的人脸区域，按场景调整曲线与色彩。逆光人像尝试局部补光，夜景保留暗部，叠加滤镜时降低优化幅度。未检测到人脸时按全图光线处理。优化过程完全在手机上完成。

点「一键优化」时照片保持原来的位置和大小，进度显示在按钮内。默认强度 85%，可以在「调节 → 自动优化」中改动。再次点「已优化」只关闭自动处理，保留滤镜和手动调整，包括开启优化后做的修改。

**实时调节与自由裁切**　拖动调节滑杆时先显示较低分辨率的结果，松手后更新高清预览。RAW 的曝光、白平衡、增强与降噪拖动中是近似效果，松手及导出时重新显影。点「裁切 → 自由」拖角或边改变选框，拖框内改变位置。也可以锁定 2:3、3:4、9:16 等比例，再移动选区。点「完成裁切」查看结果，支持撤销与重做。导出会按原图重新计算选区。

### NEF 和尼康云创

支持显影的 NEF 默认打开「RAW 显影」，适合调整白平衡、曝光或导出 16 位 TIFF。想沿用机身在拍摄时应用的配方，可选「RAW → 机内色彩」。这会读取该 NEF 内嵌的机身预览，画质和尺寸取决于文件。切回显影仍保留 RAW 调节值。若没有可用的机内预览，请切回显影或导入机身配套的 JPEG。

「滤镜 → 我的 → 尼康云创」打开[尼康云创官网](https://imagingcloud.nikon.com.cn/)。星辰的本地滤镜参考了 [Z50II 色彩示例](https://nij.nikon.com/cms/sp/z50_2/)和 [NX Studio 灵活颜色](https://nikonimglib.com/nxstdo/onlinehelp/cn/the_picture_controls_flexible_color_23.html)的调色思路，独立实现色调曲线、三段色彩和分色调整。应用未接入官方配方库，也不解析或写入 NP3。已有的标准 3D `.cube` 可在「我的」中导入。

## 智能出片

- 在编辑页点「智能出片」。按当前画面的光线、色彩和人脸特征推荐三种效果，点场景名可改选人像、日落、雪景、夜景或自然光。识别在本机进行，混合场景可能需要手动切换。
- 推荐默认 85%。按住大图对比进入面板时的画面，点数值恢复建议强度。再次点亮起的推荐或点「移除效果」可关闭智能调色。点「应用」只记一步撤销，取消不会改动原来的调节。
- 在「参考图」中从系统相册、星辰图库或样片选图。默认以 65% 匹配色调，开启「同步明暗」可同时调整反差和影调。「肤色保护」按相近色相减弱偏色，其他暖色区域也可能受影响。
- 点「存为个人滤镜」，可在「滤镜 → 我的」复用。在「智能出片 → 我的滤镜」长按可重命名、另存副本或删除。删除滤镜和参考图不影响已调色照片。
- 从「图库 → 选择 → 调色 → 个人滤镜 · 批量预览」套用，点照片可排除。只替换智能效果，保留每张照片的手动调节、普通滤镜、RAW 设置、构图和水印。可在图库撤销最近一批操作。之后单独修改过的照片会保留新的调色。
- 好友选片可用纯文本清单衔接。在「图库 → 选择 → 导出 → 复制选片清单」仅复制文件名。收到清单后打开「图库 → 筛选与排序 → 好友选片」，粘贴每行一个带扩展名的文件名。预览只匹配当前筛选范围，忽略大小写和重复行，跳过重名或找不到的文件，区分同名 JPEG 和 NEF。确认只改勾选，再点「调色」即可批量预览。清单不会自动发送，也不读取剪贴板。
- 做过 HSL、曲线、分级或去朦胧后，可在「智能出片 → 存为个人滤镜」选择仅保存专业调色，或将其与当前智能效果一起保存。保存不会替你应用或清空手动调节。便携配方不含黑白场、纹理、RAW、裁切、透视、局部蒙版、修复点及水印。
- 点面板右下角的导出按钮。两端兼容 sRGB JSON 智能配方 v1，带专业调色的配方使用 v2。文件包含名称、颜色参数、强度和保护设置，不附原片、参考图、拍摄信息或人脸数据。在「我的滤镜 → 导入配方」预览，再选择应用或保存。标准 `.cube` 固化当前强度，仅包含全图色彩变换，不含肤色保护。

## 拍摄辅助与文件管理

- 在「遥控」中开启取景，可开关实时直方图。取景画面提供有效坐标且机身开放焦区指令时，轻点画面移动对焦区。黄色框表示点击位置，是否合焦以机身为准。无法读取坐标时仍可使用机身提供的自动对焦。
- 点「合影」后再按快门，10 秒后开始拍 3 张，每张间隔 2 秒。点停止或离开页面会取消未发出的拍摄。打开「拍后回看」，可轻点取景画面右下角的新片缩略图、传入原件。合影只回看最后一张，机身未及时返回新文件时可到相机相册查看。
- 在「导入照片 → USB 直连相机」连接数据线，开启机身的 MTP/PTP 模式并授权读取。只导入选中的文件，重复原件会跳过，不写入机身。[ImageCaptureCore](https://developer.apple.com/documentation/imagecapturecore/icdevicebrowser) 需要系统允许应用读取相机内容。USB 导入不提供遥控。相机无法枚举或文件超过接口支持的长度时，请用系统文件选择器或读卡器。
- 支持 MOV、MP4、M4V 原件。相机相册可只看视频，传入「图库 → 视频」后再播放、分享或存入系统照片。能否播放取决于系统解码能力。视频不进入照片调色或智能选片。Wi-Fi 传输要求视频长度明确且小于 4 GiB，超过 160 MiB 还要求机身支持分段读取。边拍边传中的「全部照片」保留原先范围，需单独选「视频」才自动接收视频。
- 打开「图库 → 空间与备份」查看原件、编辑记录、传输文件和本机可用空间。释放预览缓存可回收预览使用的内存，保留原件、调整和续传进度。从较大文件列表移除项目需要确认，这会移除星辰中的副本和编辑记录，不影响机身或系统相册。
- 「创建图库备份」导出 `.starbackup`，含照片和视频原件、评级、编辑记录、个人滤镜、预设及引用的 LUT。**备份未加密，可能含原始定位和人像选区。请保存到可信位置。** 仅支持在星辰 iOS 版「从备份恢复」，会先校验清单和文件，再合并入库。已有完整原件和同名个人滤镜会跳过。原件丢失或被截短时，从相同内容的备份或重新导入的文件中补全，保留本机编辑和评级。请为临时文件预留空间。

## 局部、专业与智能选片

- 在「局部」中选面部、皮肤、人物、天空或背景。面部默认提亮 0.40 EV，皮肤可单独调整纹理、色温、饱和度与曝光。多人可按从左到右的顺序选择识别到的目标。系统 Vision 在本机识别人脸和人物，结合离线五官位置和颜色估算皮肤范围。合并的人物轮廓会按脸部位置划分，重叠边界可能需要手动修正。天空依据颜色、纹理与连通性估算，发丝、遮挡、反光和复杂天际线可能需要手动修正。识别失败不会自动改成全图调节。
- 局部在未裁切的原始画面上定位，红色选区仅用于预览。可反选、羽化、用画笔增减和撤销单笔，也能拖动设置渐变方向或圆形中心。每张最多 12 个选区，每个选区最多 512 笔。污点修复最多 100 处，点按或拖至取样区，再拖动金色圆点可更改最近一次取样。应用后恢复原构图。
- 「专业」提供八色 HSL，点按照片可定位色系。RGB 曲线可调整总曲线和红绿蓝分通道，色彩分级分别控制阴影、中间调和高光。明暗细节含去朦胧、黑白场与纹理。透视位于「裁切 → 透视」。每个面板可按住对比、取消或应用，应用后支持撤销。
- 在「图库 → 智能选片」分析当前列表，或先多选缩小范围。同机型、画面相近、相邻拍摄时间不超过 2 秒的照片自动成组，一组最长 20 秒。缺少机型或拍摄时间时可手动「作为一组比较」。分析优先使用未编辑的机内预览，缺少预览时尝试默认显影。按组比较清晰度、明暗溢出和眼部状态。闭眼仅作提示，建议点开复核。选「只选推荐」后确认勾选才更新图库选择，不自动删除或改星级。

**验证范围**　模拟相机和本地文件能验证应用逻辑。机身指令、USB 授权、长时间传输和实际合焦仍需使用对应固件及真机验证。

## 第一次连接 Z50II

1. 关闭其他占用相机连接的应用。Z50II 的 C 固件 1.10 起，可在「网络菜单 → 连接至智能设备 → Wi-Fi 连接（AP mode）→ [Wi-Fi 始终开启](https://onlinemanual.nikonimglib.com/z50II/zh-cn/80-06.html)」选 ON。若待机后热点消失，半按快门唤醒机身。
2. 首次直连，在机身上显示网络名和密码。在「连接相机」点「扫描机身屏幕」对准这两行文字，无需二维码。也可「从照片识别」或「手动填写」。核对后点「连接并记住」，按提示允许加入热点与访问本地网络。成功后可点「一键连接」，或在设置中打开「打开星辰时自动连接」。
3. 直连默认地址为 `192.168.1.1:15740`。使用路由器时，让机身以 STA 模式加入 iPhone 所在的网络，在「路由器 STA」填机身的 IPv4 地址并点「连接并记住地址」。应用不扫描网段。只有完成 PTP/IP 双通道握手、识别出尼康机身并打开会话后才显示已连接。
4. 相机相册与图库都可以轻点看大图、左右切换、双击或捏合放大。点「选择」后横向划过照片，保持按住再上下移动可跨行选片。停在上沿或下沿会自动滚动。沿原路划回会恢复划过前的选择，从已选照片起划可批量取消。选择中长按可预览。相机相册接近底部时会自动加载下一页。机身支持分段读取且 NEF 含有对应预览时，先读取内嵌 JPEG，放大时再取高清版本。下载的原件仍是 NEF。搜索与全选仅针对已加载的照片。点「传入图库」下载所选原件。队列支持暂停、继续与重试。单张相机照片上限 160 MiB。
5. 「边拍边传」只接收开启后新增的照片，默认仅 RAW，也可选全部或 JPEG / HEIF。支持机身新增照片事件，另有定时检查。相机不允许联机时直接按机身快门的情况下，可尝试在「遥控」中拍摄。
6. 遥控支持机身声明可用的取景、对焦、快门、倒计时与间隔拍摄。光圈、快门时间、ISO、曝光补偿、白平衡、拍摄模式、对焦模式、测光按机身返回的范围提供。锁图标表示只能读取。可以先把机身切到 M 档再刷新。设置写入后读回核对，快门指令不会在结果不明时自动重发。

### NEF 和多张连传

请保持前台，传输中会防止自动锁屏。原片优先于缩略图、参数刷新和实时取景。切到后台会停止遥控，尝试利用系统给的有限时间保存当前照片，回前台再继续。请勿依赖长期后台传图。

- 在相机相册切换格式、搜索或打开「未传入」时，已勾选的项目会保留。全选和取消全选只作用于当前筛选下已加载的项目，开始传输前可查看隐藏的勾选数量。
- 边拍边传会等机身报告有效的文件长度再入队。若收到写卡超时提示，请在写卡完成后刷新相机相册，手动选择对应文件。演示相机的接收格式不会覆盖实机偏好。
- Wi-Fi 中断时，保持应用在前台。星辰会等待网络恢复并在有限次数内尝试重连，只有核对为同一台机身后才恢复原先活动和排队的下载。手动暂停的任务保持暂停。快门、对焦和参数写入不会重发。超时后可手动连接原机，再在队列中点「继续 / 重试」。
- 支持分段的机身按响应速度在 1–8 MiB 间调整读取量。每个事务成功后才确认断点，重连会核对文件身份和断点前最多 16 KiB 的内容。缺少拍摄日期、尾部不符、系统清掉缓存时从头读取。只支持整张传输的机身需要重新传当前一张，不影响已保存的其他照片。进程被结束后，重新打开可在队列中找到暂停的实机任务。
- 权限允许时，蓝牙页可直接尝试连接上次的相机。已成功建立过的低功耗连接意外中断时，前台在 80 秒内最多重试 3 次。手动断开不会重试。

### 使用边界

- 蓝牙页支持发现、选择和建立低功耗连接，尝试读取标准设备信息和电量。蓝牙连接不代表 SnapBridge 专有配对，未实现蓝牙唤醒热点、蓝牙遥控和纯蓝牙传原片。传图与遥控走 Wi‑Fi，无需先连蓝牙。
- 默认 `FRAMEPORT_HOTSPOT=YES`，需在签名配置中启用 Hotspot Configuration 和 Access WiFi Information。使用免费团队或不具备这些权限时，在 Xcode 将 `FRAMEPORT_HOTSPOT` 设为 `NO`。在 iPhone「设置 → 无线局域网」中加入机身热点，再回到星辰。
- 支持的 NEF 用 Core Image `CIRAWFilter` 显影。系统无法解码的照片按实际能力标明「内嵌预览」或「仅保存原片」，这两种状态只允许导出原文件。若连 ImageIO 都无法识别，则报告导入失败。高光恢复、降噪和镜头校正按解码器能力显示。
- 滤镜、RGB 3D `.cube`、边框和水印在手机上处理。支持 2–65 阶、0–1 定义域、16 MB 以内的 LUT。没有向机身写入 NP3、后台常驻或远程删卡功能。
- 本地图库保存在应用沙盒。应用没有自建云同步。删除应用会移除图库和编辑记录。断网连接相机热点时，外部上传可能需要先切回能访问服务器的网络。
- 网络拒绝时检查权限、IP、机身模式与其他连接，必要时从读卡器导入。WebDAV 未对外部账号做真实上传测试。

## 安装、更新与续签

实际到期时间取决于开发签名。使用免费的 [Apple 个人团队签名](https://developer.apple.com/help/account/basics/about-your-developer-account/)，配置文件有效期为 7 天。有效期内可以反复打开。到期后需重新签名并覆盖安装。可在「设备 → 设置与帮助」查看当前签名到期时间。请勿先删除应用，否则本地图库和编辑记录也会被删除。

已有安装的手机，使用原 Mac 和原 Apple 账号，解锁 iPhone 17 Pro。如果 [Xcode 能通过无线网络访问已配对的手机](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub)，两台设备接入同一支持 IPv6 的 Wi-Fi 即可尝试安装。找不到手机时改用数据线。

双击同目录的 [安装或续签.command](安装或续签.command)。脚本检查机型、现有签名团队、应用标识和签名，再覆盖安装。不会卸载旧应用。若 Xcode 沿用了原签名，终端会提示有效期未延长。可在终端运行 `./安装或续签.command --check` 只核对匹配条件。无线安装仍需要这台 Mac，无法取消签名有效期。

首次配置或本机签名资料缺失时，在 Xcode 打开 [FramePort.xcodeproj](FramePort.xcodeproj)，选择 FramePort 目标，在 Signing & Capabilities 选择自己的开发团队和手机后运行。开启 iPhone 开发者模式，首次如提示不信任，请联网，在「设置 → 通用 → VPN 与设备管理」确认列有星辰的本人开发者账号。不要更换已有应用的 Bundle ID。

## 人像模型与许可

系统识别与 [MediaPipe 人像分割](https://developers.google.com/edge/mediapipe/solutions/vision/image_segmenter) 相互核对。备用轮廓需与独立的人脸或人体检测匹配。系统未返回有效实例或两者轮廓相差较大时，使用经过核对的本地轮廓。面部补光、皮肤调整和闭眼提示使用 [Face Landmarker](https://developers.google.com/edge/mediapipe/solutions/vision/face_landmarker) 的关键点。恢复编辑时直接读取本机保存的灰度选区。图片和识别结果不会发送给模型提供方。

Xcode 可直接编译仓库中的两个 Core ML 文件。仅重新生成模型时，需要在独立的 Python 3.10 环境安装 `coremltools==8.3.0`、`numpy==1.26.4` 和 `tflite==2.18.0`。下载 [SelfieSegmenter 方形模型 v1](https://storage.googleapis.com/mediapipe-models/image_segmenter/selfie_segmenter/float16/1/selfie_segmenter.tflite)，并复用 Android 目录中的关键点文件。转换脚本会校验输入摘要。原始模型来源、转换说明和 Apache 2.0 许可见 [PersonMatteLicense.txt](FramePort/Resources/PersonMatteLicense.txt)。

```bash
python3 tools/convert_vision_models.py selfie_segmenter.tflite FramePort/Resources/PersonMatte.mlmodel
python3 tools/convert_vision_models.py ../Android/app/src/main/assets/vision/face_landmarks_detector.tflite FramePort/Resources/PortraitPoints.mlmodel
```

## 字体许可

水印所用 [Google Fonts 开源字体](https://github.com/google/fonts) 与各自的 SIL OFL 许可文件一并保存在 [Fonts](FramePort/Resources/Fonts) 中，无需联网下载。

## 验证入口

SwiftUI，iOS 17 起，无需联网解析依赖。用 Xcode 选 iPhone 17 Pro 模拟器后运行测试。测试所需 [Z50II 的 CC0 样本](https://github.com/Himura2la/z50_2-raws) 单独准备，不打进包。先启动一次应用，把以下实际二进制文件放进模拟器该应用容器的 `Documents/FramePortFixtures/`，勿使用 Git LFS 指针。

- `DSC_0060_DX_Lossless.NEF`
- `DSC_0061_DX_HE_Star.NEF`
- `DSC_0062_DX_HE.NEF`

视频测试另需在同一目录放置可播放的小型 `Clip.mp4`，视频选择器测试还需将它添加到测试模拟器的系统照片。使用专用模拟器时可将测试进程环境变量 `XINGCHEN_SAVE_TEST_ARCHIVE` 设为 `1`，执行备份的文件选择与合并恢复。

缺少样本时，依赖相应原件的测试会跳过，TCP 测试可使用合成数据。保存测试会在专用模拟器的照片中新增一张样片，请先在该模拟器授权添加照片。测试和样片数据不依赖手机的私人图库。

| 证据入口 | 覆盖范围 |
| --- | --- |
| [PhotoTests](FramePortTests/PhotoTests.swift) | RAW 三种压缩、原文件逐字节比较、显影尺寸、TIFF 位深、LUT、损坏文件、来源格式和导出 |
| [CameraMarkTests](FramePortTests/CameraMarkTests.swift) | EXIF 解析、旧图库兼容、手填参数隔离、真实 NEF 水印与导出 |
| [ColorTests](FramePortTests/ColorTests.swift) | 滤镜对照图、收藏顺序、逆光补光、夜景和亮部保护、优化强度归零 |
| [SmartLookTests](FramePortTests/SmartLookTests.swift) | 场景推荐、参考图与肤色、旧调节保留、批量撤销和导出。将 Android 导出的配方命名为 `AndroidLook.json` 放在上述样本目录，可额外验证跨端读取，并生成 `iOSLook.json` 和 `iOSLook.cube` 供 Android 测试。专业调色 v2 的对应文件为 `AndroidPro.json`、`AndroidPro.cube` 和 `iOSPro.json`、`iOSPro.cube` |
| [LiveAssistTests](FramePortTests/LiveAssistTests.swift) | 取景焦区坐标、无效元数据与快门后新增文件识别 |
| [MovieTests](FramePortTests/MovieTests.swift) | 视频导入、重复文件、播放与相机格式筛选 |
| [USBTests](FramePortTests/USBTests.swift) | 模拟交接、取消、NEF 调整与导出、备份还原。未覆盖物理总线 |
| [ArchiveTests](FramePortTests/ArchiveTests.swift) | 合并、补全原件、回滚冲突、损坏清单及不安全记录 |
| [PrecisionTests](FramePortTests/PrecisionTests.swift) | 局部补光、天空边界、笔触、污点取样、专业调色与导出 |
| [BurstTests](FramePortTests/BurstTests.swift) | 连拍归组、眼部提示、清晰度排序与 RAW 调节隔离 |
| [EditorTests](FramePortTests/EditorTests.swift) | 拖动预览、RAW 色温方向、松手后的高清结果、裁切位置与旋转镜像 |
| [CameraTests](FramePortTests/CameraTests.swift) | 读写指令、并发串行化、分包、只读保护、机身忙、拒绝损坏回复、快门和取景 |
| [LoopbackTests](FramePortTests/LoopbackTests.swift) | 仅本机 TCP 双通道、拆包、三张 NEF 批量断线、延迟写卡、同型号换机、原片一致、设备忙、主动暂停、慢读和空闲超时。若未放入 NEF 样本，传输测试使用合成数据 |
| [LibraryTests](FramePortTests/LibraryTests.swift) | 去重、收藏、星级、批量撤销与持久化、损坏索引保护 |
| [WalkthroughTests](FramePortUITests/WalkthroughTests.swift) | 人像与 NEF 开关优化时的预览位置和尺寸、演示传图、批量调色、滤镜收藏、拖动裁切、单张与批量水印、切换机内色彩、遥控与系统照片保存 |

### 设计和协议参考

功能取舍参考 [Z 传产品说明](https://apps.apple.com/cn/app/id6830945574)。相机操作请对照 [尼康无线连接手册](https://onlinemanual.nikonimglib.com/z50II/zh-cn/24-02.html) 和 [RAW 录制](https://onlinemanual.nikonimglib.com/z50II/zh-cn/09-03-08.html)。协议编号交叉核对 [libgphoto2 的 PTP 定义](https://github.com/gphoto/libgphoto2/blob/master/camlibs/ptp2/ptp.h)。系统兼容性另见 [Apple RAW 机型列表](https://support.apple.com/en-gb/122870) 和 [热点配置权限说明](https://developer.apple.com/documentation/networkextension/nehotspotconfigurationmanager)。本应用由个人独立制作。

<details>
<summary>插图和演示样片的生成记录</summary>

以下素材由内置 imagegen 工具生成，应用内文件位于 [FramePort/Resources](FramePort/Resources)。机身插图不用于判断实际按钮、外观或设备状态。图标为独立绘制的光圈图形。

**Camera.png**

Photorealistic studio product cutout of a single black Nikon Z50II compact mirrorless camera with a mounted short NIKKOR Z DX 16-50mm lens, uncovered optical glass reflecting faint teal and amber. Accurate small white Nikon lettering on EVF and tiny Z50II model badge. View from front, slight three-quarter angle with the grip on image left, gently elevated enough to see top dials. Premium commercial photography, crisp pebbled black textures and silver-edged dials, a soft white key from upper left and warm amber rim light from right to separate from a dark interface. Entire camera and lens in frame, fills width closely, minimal clear margin, no strap or other accessories. Transparent background, clean silhouette, no floor, no cast shadow, no graphic, no additional text or watermark. Wide landscape crop.

**Summit.jpg**

Vertical 4:5 fine art landscape photograph of a single monumental jagged, snow-streaked Himalayan peak in the last rays of sunset. Glowing copper and peach sunlit granite summit high above layered indigo blue atmospheric ridges and wisps of mist, delicate gradient pale peach sky. Beautiful graphic diagonal shadows, rich filmic tones, crisp detailed texture. Full bleed single photo, no borders, text or watermark.

**Coast.jpg**

Vertical 4:5 candid travel photograph at a Japanese seaside railway crossing on a breezy summer day. Cream and green vintage Enoden train, one lone adult in a light shirt with bicycle facing the sparkling blue ocean, graphic crossing pole, power lines, distant sea haze and pale cyan sky. Analog color negative, bright, nuanced light, editorial photographic detail. Full bleed single photograph, no borders, text or watermark.

**Night.jpg**

Vertical 4:5 cinematic street photograph at twilight in a rain-wet narrow Tokyo alley, glowing vermilion lanterns around a small wooden restaurant on the right, solitary walking adult with a clear umbrella, deep teal and blue reflections, selective focus, red neon bokeh, rich moody film analog color. Single full bleed photograph, no graphic overlays, borders or watermark.

**Portrait.jpg**

Generate a single original vertical 2:3 photographic portrait, edge to edge, as an ungraded camera sample for testing everyday photo color grading. Beautiful but entirely believable documentary photography of a fictional East Asian woman about 29 years old in a light ivory fine-knit sweater over a white button-down and a cinnamon leather camera strap at a Japanese neighborhood train platform in spring. Waist-up natural portrait, slightly turned, looking past the lens toward the light with a relaxed happy smile, her loose dark hair catching a soft warm rim light, a few windblown strands, hands below frame. Her face is near the upper third, gently shaded by the backlight, just slightly underexposed but fully legible, lifelike natural skin pores and freckles, no skin retouching. Background well out of focus: dark leafy greens, small cream and peach blossoms, a light powder blue sky and one muted red railway light, soft round bokeh, sun coming through trees in the upper right with a small patch of near-white highlight, no strong flare. Captured on APS-C 56mm f/1.8. Prioritize a believable neutral, restrained, minimally processed digital camera baseline with detailed shadows, accurate materials, and a wide range of tones to test filters on. No strong color grade, no teal-orange effect, no artificial HDR, no overlays, no text, no signage, no border, no watermark, no logos. This is only the standalone original photograph.

</details>
