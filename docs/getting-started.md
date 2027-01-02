# 🚀 macOS on your Y700 Gen 5

This is for the **Lenovo Legion Y700 Gen 5 / Legion Tab, model TB323FU**. No other tablet. Not the Gen 4 either: its image would not even fit the chip.

The port's own guide starts macOS with `fastboot boot`. My tablet refuses that command: the bootloader is locked. So macOS starts from slot `a` here, and Android keeps slot `b`.

## ⚠️ What can go wrong

- **You can lose everything on the tablet.** Root and the bootloader patch are the dangerous part.
- macOS lives in ONE file inside Android's data partition, and the image knows its exact place. Never delete that file, never do a factory reset while a macOS image is installed.
- **Never touch `efisp`**, `abl` or `xbl`. On a converted tablet, `efisp` is what makes it start at all.
- Don't accept Android updates. They can take root away for good.
- Never pass a finished image on. It has Apple's and Lenovo's files in it, your tablet's calibration, and maybe your password.

## 🧰 What you need

- An Apple silicon Mac with Xcode and about 100 GB free
- The tablet with 55 GB free, charged
- A USB-C cable that carries data
- An evening

## 1. 💾 Back up, then root

Make a full backup over EDL with [LTBox](https://github.com/miner7222/LTBox) BEFORE anything else. Copy it to a second place. Then root with LTBox and [KernelSU](https://kernelsu.org). The best description is [tb323fu-linux, docs/rooting.md](https://github.com/joonhoekim/tb323fu-linux/blob/main/docs/rooting.md).

Check it:

```bash
adb shell su -c id                       # uid=0
adb shell getprop ro.boot.slot_suffix    # _b
```

It has to say `_b`. All tools here put macOS into slot `a` and expect Android in slot `b`, and they stop when that's not the case.

## 2. 🔨 Build

Follow [port/docs/from-zero.md](../port/docs/from-zero.md) from step 2 to step 12. Skip its `fastboot boot`.

Two numbers in this repo are from MY tablet: `first_lba` and `last_lba` in `port/src/UniXNU-baldur/board.toml`. Put yours in, step 4 tells you where they come from.

Lenovo also signs one file of the graphics chip anew for each firmware. The build knows 18.0.12.187 and the Chinese 2.0.12.043. With another one it stops and tells you which number to add.

**The very first start needs its own image.** Step 11 adds `data-reset=1`, which makes the place for your files. With it, every start throws away what macOS has saved. So you build twice:

1. With `data-reset=1`. Call this image `first`, and start it ONCE.
2. Take `data-reset=1` out and build again. Call this one `daily`, and keep it.

## 3. 📦 Make the image for slot `a`

Put these files from your backup into `images/`:

| File | From |
|---|---|
| `stock-boot_a.img`, `stock-vbmeta_system_a.img`, `stock-pvmfw_a.img` | slot `a` as Lenovo made it: your way back |
| `slot-b-vbmeta_system.img`, `slot-b-pvmfw.img` | slot `b`: the bootloader refuses an older `vbmeta_system` |

Then:

```bash
(cd images && shasum -a 256 *.img > SHA256SUMS)
git clone https://github.com/joonhoekim/tb323fu-linux src/joonhoekim__tb323fu-linux
tools/make-slot-a-image.sh first
```

Do the last line again with `daily` after the second build. It checks the size, Lenovo's signature block and that YOUR macOS file's position is inside.

## 4. 📲 Install it

```bash
tools/slot-a.sh check                      # only looks
tools/slot-a.sh install images/first.img   # writes slot a and reads it back
tools/slot-a.sh module                     # the button for KernelSU
```

Restart Android once, open KernelSU, tap **Start macOS**.

And ta-da! It's working. 🍎

The first start takes a few minutes. Restart from the Apple menu and Android is back.

Now install `daily` the same way. That's the one you use from now on.

## 🛟 When it doesn't start

- **Wait three minutes.** After a crash the tablet restarts into Android by itself.
- If it stays black, hold power until it restarts. Slot `a` had its one try, so Android comes.
- Read what happened: `bash port/tools/pull-log.sh 1` fetches the kernel's log. `port/logs/m3-log1` has it as text.
- Start with a careful image: step 11 of the build guide leaves out Wi-Fi, sound and USB. Add them one by one.

## 🧹 Back to a tablet without macOS

```bash
tools/slot-a.sh undo
```

That puts Lenovo's own slot `a` back. After that, and only after that, you can delete `/data/local/tmp/macos-root.img`.

## Happy Coding 🦊
