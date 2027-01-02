<h1 align="center">拯救者 Y700 五代运行 macOS</h1>

<p align="center">
  <b>骁龙平板原生运行 macOS 27.3，Android 照样保留。</b>
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-BSD--2--Clause--Patent-blue" alt="许可证：BSD-2-Clause-Patent"></a>
  <img src="https://img.shields.io/badge/macOS-27.3-black?logo=apple" alt="macOS 27.3">
  <img src="https://img.shields.io/badge/chip-Snapdragon%208%20Elite%20Gen%205-3253DC" alt="第五代骁龙 8 至尊版">
  <a href="https://github.com/sponsors/simonpham"><img src="https://img.shields.io/badge/sponsor-%E2%9D%A4-db61a2" alt="赞助"></a>
</p>

<p align="center">
  <a href="README.md">English</a> | <a href="README.vi.md">Tiếng Việt</a> | 简体中文
</p>

<p align="center">
  <a href="docs/getting-started.md">安装</a> · <a href="docs/the-tablet.md">硬件资料</a> · <a href="ROADMAP.md">路线图</a> · <a href="port/docs">驱动文档</a> · <a href="CONTRIBUTING.md">参与贡献</a> · <a href="https://lumide.dev">🦊 Lumide</a>
</p>

大家好 👋

联想拯救者 Y700 五代（海外版叫 Legion Tab Gen 5，型号 **TB323FU**，代号 **baldur**）有 16 GB 内存、165 Hz 屏幕，还有目前最强的移动芯片之一。但出厂时，它只能跑 Android 应用。

这个项目让它运行 **macOS**。

- 🍎 **原生 macOS，不是虚拟机。** 苹果自己的系统和应用，内核基于 [UniXNU](https://github.com/UniXNU/UniXNU) 构建。Metal 直接跑在 Adreno 840 上。
- 🤖 **保留 Android。** 在 KernelSU 里点一下 **Start macOS** 就进入 macOS。重启一次，就回到 Android。
- 🔌 **启动不用连电脑。** macOS 放在平板的另一个启动槽位里，不用解 BL 锁。
- 🔋 **可以带出门。** 按一下电源键就锁屏，和合盖一样。一分钟后进入睡眠，放一整晚只耗电约 1%。

<p align="center">
  <img src="docs/images/about-this-mac.webp" alt="平板上的 macOS：“关于本机”显示 Snapdragon 8 Elite Gen 5，后面是在 Lumide 里打开的本仓库，终端里显示 macOS 27.3" width="820">
</p>

<table>
  <tr>
    <td align="center" width="33%"><img src="docs/images/photo-about.webp" alt="手持平板，屏幕上运行着 macOS，打开了“关于本机”"><br>关于本机，序列号已遮住</td>
    <td align="center" width="33%"><img src="docs/images/photo-camera-back.webp" alt="平板上的 Photo Booth 拍到后面的尤克里里"><br>Photo Booth，后置摄像头</td>
    <td align="center" width="33%"><img src="docs/images/photo-camera-front.webp" alt="平板上的 Photo Booth 拍到正在拍照的手机"><br>Photo Booth，前置摄像头</td>
  </tr>
</table>

> 🧪 **现状：这是个人业余项目，只在一台平板上测试过，就是我自己这台。** 有可能清空你平板上的数据。动手之前，先看[风险说明](docs/getting-started.md#%EF%B8%8F-what-can-go-wrong)。

文档目前只有英文。

## 🚦 功能状态

更新于 2027 年 1 月 2 日。

✅ 可用，真机上用过或测试通过
🟡 部分可用，或者还没完全验证
❌ 不可用
⬜ 未测试

### 启动与系统

| | 功能 | 说明 |
|---|---|---|
| ✅ | 从 Android 启动 macOS | 在 KernelSU 里点一下，不用连电脑。偶尔会自己多重启一次 |
| ✅ | 重启回到 Android | Android 一直在槽位 `b`，数据不会丢 |
| ✅ | 崩溃后自动回到 Android | 人为制造了 14 次崩溃，14 次都回来了 |
| ✅ | 存储 | 写入后读回比对，0 错误 |
| ✅ | 日期、时间、关于本机 | |
| ✅ | 活动监视器显示 GPU 占用，温度 | GPU、大小两组 CPU 核心、电池 |
| 🟡 | 内存 | 16 GB 中 macOS 可用 12.98 GiB |
| 🟡 | Apple 账户 | 我这台可以登录，App Store 能正常安装应用。Apple Arcade 游戏一启动就会自动退出 |
| ❌ | macOS 系统更新 | 千万别更新。一个镜像只对应一个 macOS 版本号 |

### 屏幕与图形

| | 功能 | 说明 |
|---|---|---|
| ✅ | 显示、亮度、自动亮度 | |
| ✅ | 自动旋转 | 平板倒过来，画面会跟着翻转。在 Y700.app 里打开后也支持竖屏 |
| ✅ | 刷新率 | 60、90、120、165 Hz，四档都实际用过 |
| ✅ | Metal（Adreno 840） | Safari、Chrome、[Lumide](https://lumide.dev)。WebGL 绘图测试 96 项全部通过，多重采样抗锯齿（MSAA）630 种情况全部正确 |
| ✅ | OpenGL | 由 GPU 渲染，18 项绘图测试全部通过 |
| 🟡 | 游戏 | 一款用 Flutter 开发的 3D 游戏在最高画质下能跑到 90 到 95 帧，SuperTuxKart（OpenGL）能跑到 87 帧。Godot 4 的 30 个官方演示中有 29 个画面与 Mac 一致。接下来测试 Steam 和其他大型游戏引擎 |
| ✅ | GPU 卡死后自动恢复 | 桌面和打开的应用都还在 |
| 🟡 | 高级图形特性 | 还不支持网格着色器、曲面细分和间接命令缓冲区 |
| 🟡 | HDR 视频 | 能播放，颜色准不准还没比对过 |
| 🟡 | 识别照片里的文字 | 可用，由 CPU 计算 |
| ❌ | 原彩显示 | |
| ❌ | 神经网络引擎 | 这台平板上没有 macOS 能用的神经网络引擎 |

### 触控、键盘、按键

| | 功能 | 说明 |
|---|---|---|
| ✅ | 十点触控 | 每次唤醒后也正常 |
| ✅ | 屏幕键盘，带震动 | |
| ✅ | 蓝牙键盘 | |
| ✅ | 电源键和音量键 | 长按电源键弹出重启、关机窗口 |
| 🟡 | 充电时的触控 | “Try Out” 里有个开关应该能改善，还没验证 |
| 🟡 | 磁吸保护套 | 已经写好，还没用真的保护套试过 |
| ⬜ | 手写笔 | 驱动已经有了，默认关闭 |

### 声音、视频、相机

| | 功能 | 说明 |
|---|---|---|
| ✅ | 双扬声器 | 音量比 Android 小，是有意限制的 |
| ✅ | 视频硬解，YouTube 和本地视频 | H.264、HEVC、VP9、AV1，最高 4K，可同时播放八路 |
| ✅ | 前后摄像头、拍照 | |
| 🟡 | Photo Booth 录像 | 驱动已修复，还没实际录过 |
| 🟡 | Firefox 和 App Store 应用的视频硬解 | 测试通过，还没用真实视频试过 |
| 🟡 | 麦克风 | 能录音，音质还没人评价过 |
| ✅ | 视频硬件编码 | 支持 H.264 和 HEVC，1080p 约 190 帧/秒，4K 73 到 83 帧/秒。每帧耗电大约只有 CPU 编码的十三分之一。HandBrake 可直接调用 |
| ❌ | 有版权保护（DRM）的视频，比如 Apple TV | |
| ⬜ | 手电筒、灯环 | 手电筒已经写好，默认关闭。灯环还在等别人的代码 |

### 无线

| | 功能 | 说明 |
|---|---|---|
| ✅ | Wi-Fi | 断线自动重连，无线芯片崩溃后也能恢复 |
| ✅ | 蓝牙 | |
| ✅ | 蓝牙耳机 | 实际用过 |
| ✅ | 隔空投送（AirDrop） | 0.4 秒发现设备。接收 10.9 Mbit/s，发送只有 3.7，受固件限制 |
| 🟡 | 和 iPhone 隔空投送 | 新的速度只和 Mac 测过 |
| ❌ | NFC | 没有驱动 |
| ⬜ | 网络共享（SMB） | |

### 接口与外接显示器

| | 功能 | 说明 |
|---|---|---|
| ✅ | 外接 4K 60 Hz 显示器 | |
| ✅ | 平板熄屏，只用外接显示器 | 按一下电源键 |
| ✅ | USB 线连接 Mac | 不用 Wi-Fi 也有网络，还能看内核日志 |
| 🟡 | USB 键盘、鼠标、扩展坞 | 侧面接口可用。底部接口刚支持，还要再验证 |
| 🟡 | 外接显示器零拷贝输出 | 发热更低，还没接真的显示器试过 |
| 🟡 | 外接显示器上的鼠标 | 拖动窗口时可能卡顿 |
| ⬜ | 60 Hz 以上的显示器，显示器播放声音 | |
| ⬜ | microSD 卡 | |

### 续航与发热

| | 功能 | 说明 |
|---|---|---|
| ✅ | 充电、电量显示、过热保护 | |
| ✅ | 按电源键相当于合盖 | 立即锁屏，一分钟后睡眠。第一天熄屏功耗是 3.7 W |
| ✅ | 真正的睡眠 | 整颗芯片都会睡眠，按电源键唤醒。第一个整晚只耗电约 1%：7 小时 33 分钟里睡了 7 小时 31 分钟。插着数据线实测 0.16 W，Android 为 0.09 W。使用 USB 或播放声音时不会睡眠 |
| 🟡 | 放在包里过夜 | 还没测试 |
| 🟡 | 充电上限 80% | 还没观察过一次完整充电 |
| 🟡 | 使用时发热 | 比第一天凉快很多。最低亮度、亮屏空闲：整机 2.2 W |

每个驱动在 [`port/docs`](port/docs) 里都有单独一页，写明问题原因和实测数据。后续计划见[路线图](ROADMAP.md)。

## 📦 安装

安装步骤见 [docs/getting-started.md](docs/getting-started.md)。需要一个晚上的时间，Mac 上留出约 100 GB 空间。

这里不提供现成的镜像，以后也不会提供。镜像里有苹果和联想的文件，我不能分发。构建时会从苹果服务器和你自己的平板上获取这些文件。

## 🧭 启动流程

```text
Android (slot b) ── Start macOS ──▶ slot a，只启动一次
                                      │
                                      ├─ UEFI (Mu-Silicium)
                                      ├─ UniXNU：苹果的内核，加上我们的补丁和驱动
                                      └─ macOS 27.3，放在 Android 数据分区的一个文件里
重启或崩溃 ───────────────────────▶ Android (slot b)
```

槽位 `a` 每次只有一次启动机会。不管 macOS 出什么问题，下次启动都会回到 Android。

## 🗂️ 目录结构

| 目录 | 内容 |
|---|---|
| [`port/`](port) | 移植本体：内核补丁、驱动、图形驱动补丁和构建脚本 |
| [`start-macos/`](start-macos) | KernelSU 模块，提供 **Start macOS** 按钮 |
| [`tools/slot-a.sh`](tools/slot-a.sh) | 检查平板，把镜像刷入槽位 `a`，也可以还原 |
| [`tools/live/`](tools/live) | 真机测试脚本：功耗、唤醒、视频、图形、睡眠 |
| [`tools/`](tools) | 小型测试程序，每个一个目录 |
| [`docs/`](docs) | 安装指南，以及这台平板的硬件资料 |

## 🙏 致谢

- [juniorWee/y700-gen5-macos](https://github.com/juniorWee/y700-gen5-macos)：本项目基于这个移植，保留了完整的提交历史。我的修复也会提交回去。
- [UniXNU](https://github.com/UniXNU/UniXNU)、UniXNU-sheng 和 [NativeMetal](https://github.com/UniXNU/NativeMetal)：整个项目的基础。
- [MiaM1ku/Y700-5th-Gen-macOS](https://github.com/MiaM1ku/Y700-5th-Gen-macOS)：同一台平板的另一个 macOS 移植，做法不同。我们互相分享修复。
- [joonhoekim/tb323fu-linux](https://github.com/joonhoekim/tb323fu-linux) 和 [LTBox](https://github.com/miner7222/LTBox)：有了它们，这台平板才能折腾起来。

其他来源按文件列在 [THIRD_PARTY.md](THIRD_PARTY.md)。

## 📄 许可证

[BSD-2-Clause-Patent](LICENSE)，文件中另有说明的除外。macOS 归苹果所有，固件归联想和高通所有。本仓库不包含他们的任何文件。

## Happy Coding 🦊
