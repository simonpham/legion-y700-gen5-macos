<h1 align="center">在拯救者 Y700 五代上运行 macOS</h1>

<p align="center">
  <b>骁龙平板上的真 macOS 27.3，安卓照样保留。</b>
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
  <a href="docs/getting-started.md">开始安装</a> · <a href="docs/the-tablet.md">这台平板</a> · <a href="ROADMAP.md">路线图</a> · <a href="port/docs">驱动文档</a> · <a href="CONTRIBUTING.md">参与贡献</a> · <a href="https://lumide.dev">🦊 Lumide</a>
</p>

大家好 👋

联想拯救者 Y700 五代（海外版叫 Legion Tab Gen 5，型号 **TB323FU**，代号 **baldur**）有 16 GB 内存、165 Hz 屏幕，还有目前最快的移动芯片之一。出厂时，它只能跑手机和平板应用。

这个仓库让它跑 **macOS**。

- 🍎 **真正的 macOS，不是虚拟机。** 苹果自己的系统和应用，内核用 [UniXNU](https://github.com/UniXNU/UniXNU) 构建。Metal 直接跑在 Adreno 840 上。
- 🤖 **安卓保留。** 在 KernelSU 里点一下 **Start macOS** 就进入 macOS。重启一次，又回到安卓。
- 🔌 **启动时不需要电脑。** macOS 放在平板的第二个启动槽位里，Bootloader 保持锁定。
- 🔋 **可以带出门。** 按一下电源键，就像合上笔记本一样锁定，功耗约 0.6 W。

<p align="center">
  <img src="docs/images/about-this-mac.webp" alt="平板上的 macOS：“关于本机”显示 Snapdragon 8 Elite Gen 5，后面是在 Lumide 里打开的本仓库，终端里显示 macOS 27.3" width="820">
</p>

> 🧪 **现状：这是业余项目，我只在一台平板上测试，就是我自己的那台。** 它有可能清空你的平板。动手之前，先读[可能出什么问题](docs/getting-started.md#%EF%B8%8F-what-can-go-wrong)（英文）。

链接里的文档目前都是英文。

## 🚦 哪些能用，哪些不能用

最后更新：2026 年 12 月 30 日。

✅ 能用，在平板上亲手用过或测试通过
🟡 能用但有限制，或者还没有完全验证
❌ 不能用
⬜ 从没试过

### 启动与系统

| | 功能 | 说明 |
|---|---|---|
| ✅ | 从安卓启动 macOS | 在 KernelSU 里点一下，不需要电脑。偶尔会自己多启动一次 |
| ✅ | 重启回到安卓 | 安卓一直在槽位 `b`，什么都不会丢 |
| ✅ | 崩溃后回到安卓 | 自动完成，故意制造的 14 次崩溃全部成功返回 |
| ✅ | 存储 | 写入、读回、逐一比对：0 个错误 |
| ✅ | 日期、时间、关于本机 | |
| ✅ | 活动监视器显示图形负载，温度 | 图形芯片、两组核心、电池 |
| 🟡 | 内存 | 16 GB 里 macOS 能用 12.98 GiB |
| 🟡 | Apple 账户 | 本项目所基于的移植版的作者能用，我这台还没验证 |
| ❌ | macOS 更新 | 千万不要安装更新。一个镜像只对应一个 macOS 版本 |

### 屏幕与图形

| | 功能 | 说明 |
|---|---|---|
| ✅ | 显示、亮度、自动亮度 | |
| ✅ | 旋转 | 自动翻转。在 Y700.app 里打开后也支持竖屏 |
| ✅ | 刷新率 | 60、90、120、165 Hz，四档都亲手用过 |
| ✅ | Adreno 840 上的 Metal | Safari、Chrome、[Lumide](https://lumide.dev)。WebGL：96 项绘图测试全部正确 |
| ✅ | 图形芯片卡死后恢复 | 桌面和所有程序都还在 |
| 🟡 | 特殊的图形程序 | 还缺网格着色器、曲面细分和间接命令缓冲区 |
| 🟡 | HDR 影片 | 能播放。颜色准不准还没有判断 |
| 🟡 | 识别照片里的文字 | 能用，由处理器完成 |
| ❌ | 原彩显示 | |
| ❌ | 神经网络引擎 | 这里没有 macOS 能用的神经网络引擎 |
| 🟡 | OpenGL | 能用，但由处理器绘制，比较慢。走图形芯片的快速方式已经做好，等着在平板上测试 |

### 触摸、键盘、按键

| | 功能 | 说明 |
|---|---|---|
| ✅ | 触摸，十指 | 每次唤醒后也正常 |
| ✅ | 屏幕键盘，带振动 | |
| ✅ | 蓝牙键盘 | |
| ✅ | 电源键和音量键 | 长按电源键会显示重新启动和关机 |
| 🟡 | 充电时触摸 | “Try Out” 里有一个开关应该能改善，还没验证 |
| 🟡 | 磁吸保护盖 | 已经做好，还没用真的保护盖试过 |
| ⬜ | 手写笔 | 驱动已经有了，目前关闭 |

### 声音、视频、摄像头

| | 功能 | 说明 |
|---|---|---|
| ✅ | 两个扬声器 | 比安卓里小声，这是故意的 |
| ✅ | 用视频芯片播放 YouTube 和影片 | H.264、HEVC、VP9、AV1，最高 4K，可同时播放八个 |
| ✅ | 前后摄像头、拍照 | |
| 🟡 | 在 Photo Booth 里录像 | 驱动已经修好，还没亲手验证 |
| 🟡 | Firefox 和 App Store 应用使用视频芯片 | 测试通过，还需要用真的影片试一次 |
| 🟡 | 麦克风 | 能录音，音质还没有人评价过 |
| 🟡 | 制作视频（编码） | 由处理器完成，芯片的编码器目前关闭 |
| ❌ | 受版权保护的影片（Apple TV 之类） | |
| ⬜ | 手电筒、灯环 | 手电筒已经做好但没打开，灯环在等别人的代码 |

### 无线

| | 功能 | 说明 |
|---|---|---|
| ✅ | Wi-Fi | 会自己重新连上，芯片崩溃后也一样 |
| ✅ | 蓝牙 | |
| ✅ | 蓝牙耳机 | 亲手用过 |
| ✅ | 隔空投送 | 0.4 秒就能发现设备。接收 10.9 Mbit/s，发送只有 3.7，这是固件的限制 |
| 🟡 | 和 iPhone 隔空投送 | 新的速度只和 Mac 测过 |
| ❌ | NFC | 没有驱动 |
| ⬜ | 网络共享文件夹 | |

### 接口与显示器

| | 功能 | 说明 |
|---|---|---|
| ✅ | 4K 60 Hz 显示器 | |
| ✅ | 平板熄屏，在显示器上继续工作 | 按电源键 |
| ✅ | 用 USB 线连接 Mac | 不用 Wi-Fi 也有网络，还能看内核日志 |
| 🟡 | USB 键盘、鼠标、扩展坞 | 侧面的接口能用。底部接口的支持是新加的，还需要验证 |
| 🟡 | 显示器画面不再逐帧复制 | 发热更低，还没用真的显示器试过 |
| 🟡 | 在显示器上用鼠标 | 拖动窗口时可能会卡顿 |
| ⬜ | 高于 60 Hz 的显示器，通过显示器播放声音 | |
| ⬜ | microSD 卡 | |

### 电池与发热

| | 功能 | 说明 |
|---|---|---|
| ✅ | 充电、电量显示、过热保护 | |
| ✅ | 电源键就像合上笔记本 | 立即锁定，功耗约 0.6 W。第一天还是 3.7 W |
| 🟡 | 真正的睡眠 | macOS 会自己睡眠，每次 15 分钟，然后醒来。功耗 0.6 W，8 小时约用掉 14 % 的电。我的目标是一半以下。默认关闭 |
| 🟡 | 在包里放一晚 | 还没测试 |
| 🟡 | 充电上限 80 % | 还没有完整观察过一次充电 |
| 🟡 | 使用时的发热 | 比第一天凉快很多。亮屏、什么都不做、最低亮度：2.2 W |

每个驱动在 [`port/docs`](port/docs) 里都有自己的一页，写着原因和实测数字。接下来要做什么，看[路线图](ROADMAP.md)。

## 📦 开始安装

照着这份指南做：[docs/getting-started.md](docs/getting-started.md)（英文）。留出一个晚上，Mac 上准备大约 100 GB 空间。

这里没有现成的镜像可以下载，以后也不会有。镜像里会包含苹果和联想的文件，我不能分享。构建时，这些文件来自苹果的服务器和你自己的平板。

## 🧭 启动过程

```text
Android (slot b) ── Start macOS ──▶ slot a，只启动一次
                                      │
                                      ├─ UEFI (Mu-Silicium)
                                      ├─ UniXNU：苹果的内核，加上我们的补丁和驱动
                                      └─ macOS 27.3，来自安卓数据分区里的一个文件
重启，或者崩溃 ────────────────────▶ Android (slot b)
```

槽位 `a` 只有一次机会。不管 macOS 里发生什么，下一次启动都是安卓。

## 🗂️ 仓库里有什么

| 文件夹 | 内容 |
|---|---|
| [`port/`](port) | 移植本体：内核补丁、驱动、图形驱动的补丁和构建脚本 |
| [`start-macos/`](start-macos) | 带 **Start macOS** 按钮的 KernelSU 模块 |
| [`tools/slot-a.sh`](tools/slot-a.sh) | 检查平板，把镜像写入槽位 `a`，也能再取出来 |
| [`tools/live/`](tools/live) | 我在运行中的平板上用的测试：功耗、唤醒、影片、图形、睡眠 |
| [`tools/`](tools) | 小测试程序，每个一个文件夹 |
| [`docs/`](docs) | 安装指南，以及我对这台平板的了解 |

## 🙏 站在大家的肩膀上

- [juniorWee/y700-gen5-macos](https://github.com/juniorWee/y700-gen5-macos)：本项目就是从这个移植版发展来的，完整历史都在这里。我的修复也会提交回去。
- [UniXNU](https://github.com/UniXNU/UniXNU)、UniXNU-sheng 和 [NativeMetal](https://github.com/UniXNU/NativeMetal)：一切的基础。
- [MiaM1ku/Y700-5th-Gen-macOS](https://github.com/MiaM1ku/Y700-5th-Gen-macOS)：用自己的方式在同一台平板上运行 macOS。我们互相交换修复。
- [joonhoekim/tb323fu-linux](https://github.com/joonhoekim/tb323fu-linux) 和 [LTBox](https://github.com/miner7222/LTBox)：让这台平板开放了起来。

其他所有人，按文件列在 [THIRD_PARTY.md](THIRD_PARTY.md) 里。

## 📄 许可证

[BSD-2-Clause-Patent](LICENSE)，文件里另有说明的除外。macOS 属于苹果，固件属于联想和高通。这个仓库里没有他们的任何文件。

## Happy Coding 🦊
