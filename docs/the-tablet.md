# 📱 What I know about the TB323FU

Facts from my own tablet, a Chinese unit on international (ROW) firmware 18.0.12.187, Android 16, 16 GB of memory, 512 GB of storage. Yours can differ, so check before you write anything.

## The basics

| | |
|---|---|
| Name | Lenovo Legion Y700 Gen 5, Legion Tab Gen 5, code name `baldur` |
| Chip | SM8850P, Snapdragon 8 Elite Gen 5, Adreno 840 |
| Screen | 1904 x 3040, up to 165 Hz |
| Wi-Fi and Bluetooth | WCN7860 |
| Touch | Novatek, ten fingers |
| Ports | Two USB-C. The bottom one does USB 3 and a monitor, the side one only USB 2 |

## Booting

- The bootloader stays **locked**. `fastboot boot` answers `unknown command`.
- `efisp` holds the patch that LTBox wrote. On a converted tablet it is what makes the firmware start at all. **Never erase or replace it.**
- The two slots are not equal. On my tablet Android runs from `b`, and many guides assume `a`.
- The bootloader enforces the rollback number in `vbmeta_system`. An older slot `a` needs the signed `vbmeta_system` and `pvmfw` from slot `b`.
- A slot with one try left gets exactly one start. If that system doesn't mark itself good, the bootloader goes back to the other slot. That's what makes all this safe.
- Android names its disks anew at every start. Always go through `/dev/block/by-name`.

## When it's black

- A crash of macOS restarts into Android by itself, after about half a minute.
- A bus that hangs hard ends in Qualcomm's crash dump mode. The Mac sees USB `05c6:900E`. Only a long press of power gets you out.
- A hypervisor (Gunyah) watches the kernel. Nobody pings it for 30 seconds, and it restarts the tablet.

## USB from a Mac

Large files stall with adb's default settings. This one works:

```bash
ADB_LIBUSB=0 adb push -Z FILE /data/local/tmp/
```

Send pieces of 128 MB and check each one.

## Power, so you can compare

Measured on the battery, lowest brightness, Wi-Fi on:

| | |
|---|---|
| First day, screen dark | 3.7 W |
| Now, screen dark, macOS awake | 0.6 to 0.7 W |
| Now, macOS asleep (off by default) | 0.60 W, weighed over half an hour |
| Android, screen dark | about 0.4 W |
| Screen on, nothing to do | 2.2 to 2.5 W |

How each saving was found is in [port/docs/baldur-idle.md](../port/docs/baldur-idle.md) and [port/docs/baldur-sleep.md](../port/docs/baldur-sleep.md).
