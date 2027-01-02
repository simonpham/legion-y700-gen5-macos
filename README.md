<h1 align="center">macOS on the Legion Y700 Gen 5</h1>

<p align="center">
  <b>Real macOS 27.3 on a Snapdragon tablet. Android stays.</b>
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-BSD--2--Clause--Patent-blue" alt="License: BSD-2-Clause-Patent"></a>
  <img src="https://img.shields.io/badge/macOS-27.3-black?logo=apple" alt="macOS 27.3">
  <img src="https://img.shields.io/badge/chip-Snapdragon%208%20Elite%20Gen%205-3253DC" alt="Snapdragon 8 Elite Gen 5">
  <a href="https://github.com/sponsors/simonpham"><img src="https://img.shields.io/badge/sponsor-%E2%9D%A4-db61a2" alt="Sponsor"></a>
</p>

<p align="center">
  English | <a href="README.vi.md">Tiếng Việt</a> | <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <a href="docs/getting-started.md">Get started</a> · <a href="docs/the-tablet.md">The tablet</a> · <a href="ROADMAP.md">Roadmap</a> · <a href="port/docs">Driver docs</a> · <a href="CONTRIBUTING.md">Contribute</a> · <a href="https://lumide.dev">🦊 Lumide</a>
</p>

Hi folks 👋

The Lenovo Legion Y700 Gen 5 (also sold as Legion Tab Gen 5, model **TB323FU**, code name **baldur**) has 16 GB of memory, a 165 Hz screen and one of the fastest mobile chips there is. Out of the box it runs phone apps.

This repo puts **macOS** on it.

- 🍎 **Real macOS, not a virtual machine.** Apple's own system and apps, on a kernel built with [UniXNU](https://github.com/UniXNU/UniXNU). Metal runs on the Adreno 840.
- 🤖 **Android stays.** Tap **Start macOS** in KernelSU and you're in. Restart, and Android is back.
- 🔌 **No computer needed to start it.** macOS sits in the tablet's second boot slot. The bootloader stays locked.
- 🔋 **Made to be carried.** Press power and it locks like a closed lid. A minute later it sleeps. A whole night took about 1 % of the battery.

<p align="center">
  <img src="docs/images/about-this-mac.webp" alt="macOS on the tablet: About This Mac says Snapdragon 8 Elite Gen 5, and behind it this repo is open in Lumide, with a terminal that says macOS 27.3" width="820">
</p>

<table>
  <tr>
    <td align="center" width="33%"><img src="docs/images/photo-about.webp" alt="The tablet in a hand, with macOS on its screen and About This Mac open"><br>About This Mac, serial number covered</td>
    <td align="center" width="33%"><img src="docs/images/photo-camera-back.webp" alt="Photo Booth on the tablet shows the ukulele behind it"><br>Photo Booth, back camera</td>
    <td align="center" width="33%"><img src="docs/images/photo-camera-front.webp" alt="Photo Booth on the tablet shows the phone that takes this photo"><br>Photo Booth, front camera</td>
  </tr>
</table>

> 🧪 **Status: it's a hobby project, and I test it on ONE tablet: mine.** It can erase yours. Read [what can go wrong](docs/getting-started.md#%EF%B8%8F-what-can-go-wrong) first.

## 🚦 What works, what doesn't

Last update: 2 January 2027.

✅ works, by hand or in a test on the tablet
🟡 works with a catch, or not fully checked yet
❌ doesn't work
⬜ never tried

### Start and system

| | Part | Good to know |
|---|---|---|
| ✅ | Start macOS from Android | One tap in KernelSU, no computer. Once in a while it starts a second time by itself |
| ✅ | Restart back into Android | Android stays in slot `b`, nothing is lost |
| ✅ | Back to Android after a crash | By itself, 14 of 14 crashes made on purpose |
| ✅ | Storage | Written, read back and compared: 0 errors |
| ✅ | Date, time, About This Mac | |
| ✅ | Activity Monitor with graphics load, temperatures | Graphics, both groups of cores, battery |
| 🟡 | Memory | macOS gets 12.98 GiB of the 16 |
| 🟡 | Apple Account | Signed in on mine, and the App Store installs programs. Apple Arcade games end themselves at the start |
| ❌ | macOS updates | NEVER install one. An image fits exactly one macOS build |

### Screen and graphics

| | Part | Good to know |
|---|---|---|
| ✅ | Display, brightness, automatic brightness | |
| ✅ | Rotation | Turns over by itself. Upright too, if you allow it in Y700.app |
| ✅ | Refresh rate | 60, 90, 120 and 165 Hz, all four used by hand |
| ✅ | Metal on the Adreno 840 | Safari, Chrome, [Lumide](https://lumide.dev). WebGL: 96 of 96 drawing tests right. Antialiasing works, 630 of 630 cases |
| ✅ | OpenGL | The graphics chip draws it. All 18 drawing tests are right |
| 🟡 | Games | A 3D game made with Flutter runs at 90 to 95 frames per second in full quality, SuperTuxKart (OpenGL) at 87. 29 of 30 of Godot 4's own demos look as on a Mac. Steam and the other big engines are next |
| ✅ | Recovery from a graphics hang | The desktop and all programs stay |
| 🟡 | Special graphics programs | Mesh shaders, tessellation and indirect command buffers are missing |
| 🟡 | HDR films | They play. Whether the colours are right is not judged yet |
| 🟡 | Text recognition in photos | Works, on the processors |
| ❌ | True Tone | |
| ❌ | Neural Engine | There is none for macOS here |

### Touch, keyboard, buttons

| | Part | Good to know |
|---|---|---|
| ✅ | Touch, ten fingers | Also after every wake |
| ✅ | On-screen keyboard, with vibration | |
| ✅ | Bluetooth keyboard | |
| ✅ | Power and volume buttons | A long press shows Restart and Shut Down |
| 🟡 | Touch while charging | A switch in "Try Out" should make it better, not checked yet |
| 🟡 | Magnetic cover | Built, not tried with a real cover |
| ⬜ | Pen | Driver is there, switched off |

### Sound, video, cameras

| | Part | Good to know |
|---|---|---|
| ✅ | Both speakers | Quieter than in Android, on purpose |
| ✅ | YouTube and films on the video chip | H.264, HEVC, VP9 and AV1 up to 4K, eight at once |
| ✅ | Front and rear camera, photos | |
| 🟡 | Recording a film in Photo Booth | Fixed in the driver, not checked by hand yet |
| 🟡 | Firefox and App Store programs on the video chip | Works in tests, needs a real film |
| 🟡 | Microphones | They record. Nobody has judged the sound yet |
| ✅ | Making videos (encoding) | H.264 and HEVC on the video chip: about 190 pictures a second in 1080p, 73 to 83 in 4K. A picture takes about 13 times less energy than on the processors. HandBrake finds it by itself |
| ❌ | Protected films (Apple TV and the like) | |
| ⬜ | Torch, light ring | The torch is built but off, the ring waits for other people's code |

### Wireless

| | Part | Good to know |
|---|---|---|
| ✅ | Wi-Fi | Comes back by itself, also after its chip crashed |
| ✅ | Bluetooth | |
| ✅ | Bluetooth headphones | Used by hand |
| ✅ | AirDrop | Found in 0.4 s. 10.9 Mbit/s in, only 3.7 out: the firmware's limit |
| 🟡 | AirDrop with an iPhone | The new speed is only measured with a Mac |
| ❌ | NFC | No driver |
| ⬜ | Network shares | |

### Ports and monitor

| | Part | Good to know |
|---|---|---|
| ✅ | 4K monitor at 60 Hz | |
| ✅ | Tablet dark, work goes on at the monitor | Press power |
| ✅ | USB cable to a Mac | A network and the kernel's log, without Wi-Fi |
| 🟡 | USB keyboard, mouse, hub | Work at the side connector. The bottom one is new and needs a check |
| 🟡 | Monitor without copying each picture | Cooler, never tried with a real monitor |
| 🟡 | Mouse on the monitor | Dragging a window can jerk |
| ⬜ | Monitors faster than 60 Hz, sound over the monitor | |
| ⬜ | microSD | |

### Battery and heat

| | Part | Good to know |
|---|---|---|
| ✅ | Charging, battery level, heat protection | |
| ✅ | Power button like a closed lid | Locks at once, then sleeps a minute later. With the screen dark it took 3.7 W on the first day |
| ✅ | Real sleep | The whole chip sleeps, and a press of power wakes it. My first full night took about 1 % of the battery: asleep for 7 h 31 min of 7 h 33 min. At the cable I measure 0.16 W, and 0.09 W for Android. It stays awake while USB is in use or sound plays |
| 🟡 | A night in a bag | Not tested yet |
| 🟡 | Charge limit of 80 % | Not watched over a full charge |
| 🟡 | Heat in use | Much cooler than on the first day. Screen on, nothing to do, lowest brightness: 2.2 W |

Every driver has its own page with causes and numbers in [`port/docs`](port/docs). What comes next is in the [roadmap](ROADMAP.md).

## 📦 Get started

The right guide is [docs/getting-started.md](docs/getting-started.md). Plan an evening and about 100 GB on your Mac.

There is no download with a ready image, and there won't be one. It would contain Apple's and Lenovo's files, which I can't share. The build takes them from Apple's servers and from YOUR tablet.

## 🧭 How it starts

```text
Android (slot b) ── Start macOS ──▶ slot a, for ONE start
                                      │
                                      ├─ UEFI (Mu-Silicium)
                                      ├─ UniXNU: Apple's kernel, our patches and drivers
                                      └─ macOS 27.3, from one file on Android's data partition
restart, or a crash ──────────────▶ Android (slot b)
```

Slot `a` gets one try. Whatever happens in macOS, the next start is Android.

## 🗂️ What's inside

| Folder | What it is |
|---|---|
| [`port/`](port) | The port itself: kernel patches, drivers, the graphics driver's patches and the build |
| [`start-macos/`](start-macos) | The KernelSU module with the **Start macOS** button |
| [`tools/slot-a.sh`](tools/slot-a.sh) | Checks the tablet, writes an image to slot `a`, and takes it back out |
| [`tools/live/`](tools/live) | What I test with on the running tablet: power, wake-ups, films, graphics, sleep |
| [`tools/`](tools) | Small test programs, one folder each |
| [`docs/`](docs) | The guide and what I know about the tablet |

## 🙏 Standing on shoulders

- [juniorWee/y700-gen5-macos](https://github.com/juniorWee/y700-gen5-macos) is the port this one grew from, with its whole history in here. My fixes go back there too.
- [UniXNU](https://github.com/UniXNU/UniXNU), UniXNU-sheng and [NativeMetal](https://github.com/UniXNU/NativeMetal) are the foundation of everything.
- [MiaM1ku/Y700-5th-Gen-macOS](https://github.com/MiaM1ku/Y700-5th-Gen-macOS) runs macOS on the same tablet in its own way. We trade fixes.
- [joonhoekim/tb323fu-linux](https://github.com/joonhoekim/tb323fu-linux) and [LTBox](https://github.com/miner7222/LTBox) made this tablet open up.

Everyone else, file by file, is in [THIRD_PARTY.md](THIRD_PARTY.md).

## 📄 License

[BSD-2-Clause-Patent](LICENSE), except where a file says otherwise. macOS belongs to Apple and the firmware to Lenovo and Qualcomm. Nothing of theirs is in this repo.

## Happy Coding 🦊
