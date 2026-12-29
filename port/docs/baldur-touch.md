# Touch screen: NT36536 on SPI

`package/BaldurTouch`. Works: ten fingers as macOS's own direct touch, five fingers held for 1.5 s switch to a pointer and back. The pen is written
and not tried (it wants an AP500U and the panel at 120 Hz).

| file | what |
|---|---|
| `BaldurTouch.cpp` | clocks, pins, start, the loop that reads and reports |
| `BaldurGpiSpi.cpp` | SPI through the GPI DMA engine |
| `BaldurNvtProtocol.c` | the controller: firmware download (it has no flash), the report's layout |
| `TouchNative.h`, `TouchScreenHid.h` | contacts as a HID touch screen |
| `TouchGesture.h`, `TouchHid.h` | contacts as a pointer |
| `TouchLatch.h` | when the controller has to be read at all |
| `TouchLine.h` | its announcement as an interrupt |

Boot arguments are listed at the top of `BaldurTouch.cpp`. The firmware comes out of the tablet's own vendor partition and is not in this repository.

## Reading only when there is news

The loop used to read the controller at every turn: 67 bytes at 4.8 MHz, about 0.14 ms with a processor waiting for it, 250 times a second at rest and up to
900 times with a finger down. That was most of what the kernel did on an idle tablet (4 % of a core).

The controller pulses its interrupt pin (GPIO 158) for each new report. The pulse is too short to be seen by looking at the level, but the pin controller can
keep it: with detection set to both edges and the raw status enabled (register +8), an edge sets bit 0 of the status (register +0xc) until 0 is written there.
The interrupt itself stays disabled, so nobody has to handle one. The loop looks at that bit, which costs one register read, and reads the controller only when
it is set. At least every 8 ms with a finger down and every 48 ms without one it reads anyway.

It does not take this on trust. Until 200 changed reports were announced by the bit, with at most one in a hundred that was not, everything is read as
before. Only while nobody touches the screen it is read 62 times a second instead of 250: fingers alone can bring the proof, and a tablet nobody touches after its start would be read at full pace for ever. Should the bit be mute, a touch then begins 16 ms late at the most. Three unannounced changes in a row later on switch it off until the next start. `tests/touch_latch.cpp` plays a good pin, a dead one, one whose bit is
always set and one that dies half way.

Log: `BALDUR Touch: announcements believed: N changes announced, M not; R reads, S spared`. Off with `baldur-touch-latch=0`.

## The announcement as an interrupt

Looking at the bit still costs a turn of the loop: 209 a second on a lit tablet that nobody touches, each with a timer. `baldur-touch-line=1`, or live
`debug.baldur_touch_line`, lets the pin controller tell instead (`TouchLine.h`): the pin rings at its rising edge, as Lenovo's device tree says, on the line all pins
share (INTID 240, SPI 208, level). INTID 888 is the serial engine's own interrupt, not this one.

The rest stays as it is: the bit has to prove itself with 200 reports, and a line that is mute, does not stop (another pin's bit) or whose announcements are missing is
given up; the loop then looks at the bit again. In the test (`tests/touch_line.cpp`) the loop turns 9 times a second at rest and 251 times with a moving finger, against
607, and a finger waits 1.3 ms at the most instead of 4.1. The line is masked while the controller sleeps with the glass.

Off until it has run on the tablet. State: `sysctl debug.baldur_touch_state` ("line on, N rings, M of others"), log: `BALDUR Touch: the pin's line is on`.

`baldur-touch-chunk=N` (default 64, as before; up to 4096): bytes per SRAM write of the firmware download. 4096 means one DMA transfer per
write and saves about 290 ms of the 720 ms download (host test: 56 instead of 966 transfers); the log line `firmware ... in N ms, 4096-byte writes`
shows it. Build 87 tries it in the lab image first.

**State 2026-12-23: host tests only, not yet run on the tablet.**

## The lock screen

The password field of the lock screen takes keys only from keyboards macOS trusts. Ours typed nothing into it, neither as an `IOHIDUserDevice`
(rounds 59, 60: Secure Event Input ignores an unentitled user-space keyboard; Nothing1024's port makes one work with the
`com.apple.developer.hid.virtual.device` entitlement and a trust-cache entry) nor as the kernel's own HID keyboard (`TB323FU Keys`, rounds 62 to 64:
the same keyboard types into TextEdit; the field had the focus and stayed empty). A USB keyboard works. So since build 90 the lock screen gets
macOS's own Accessibility Keyboard (`UAVirtualKeyboardSetEnabled` and `launchctl kickstart gui/UID/com.apple.AssistiveControl`, as the Gen 4 port's
`nativeOnce` does), ours leaves with the lock and comes back with the desktop (`package/BaldurDesktop/osk/baldur-osk.m`, `appleAtLock`). Round 66
showed it on the lock screen, and the owner confirmed on the tablet that the password typed on it unlocks.

The kernel keyboard's first key opened Keyboard Setup Assistant ("Your Novatek device cannot be identified") until tune.sh seeded
`/Library/Preferences/com.apple.keyboardtype.plist` with `20566-6900-0` and `20566-6900-33` = 40 (ANSI), keyed product-vendor-country code.

## When the firmware is loaded again

The controller has no memory of its own for its firmware: it is loaded at the start and after every sleep of the glass, since the touch controller is a part of the panel's
chip. It is loaded again when it hangs, and `TouchHealth.h` decides that. The controller's watchdog writes 0xfd or 0xfe into the report and announces it. Lenovo's driver
(`nvt_36xxx.ko`, read as code) loads the firmware again after more than ten such announcements in a row, and so does this one now. For a silent hang it waits three seconds.

Before 2026-12-28 five *readings* were enough, 20 ms, whether announced or not, and after five reloads the driver stopped for good. In logs 22 and 24 that happened at the
second wake: the new firmware had started (state 0xa1), the first five readings brought the pattern (left from before or its own, the logs cannot tell), five reloads followed
within four seconds, and touch was gone until the next start.
Now the old report is cleared before the firmware starts, every further try waits twice as long (one second to one minute), and it never stops trying. A sleep of the glass begins
afresh. In the log: `reload N, M in a row`, and `the controller said for N ms that it hangs` when it went on by itself.
Each start of the transfer engine also took new memory and new windows, and after 200 failed transfers it stayed dead for good, restarted or not. Both are gone.

## The charger

A charger moves the tablet's ground, and the panel's sensors see that as touches. The controller's firmware measures in another way once it is told that a charger
is there. This tablet's Android tells it at each change (`nvt_set_charger` in `nvt_36xxx.ko`: host command `0x53` plugged in, `0x51` taken out); until 29 December
this port never did, and neither do the other ports. minghangfeng's port saw phantom touches with noisy chargers and drops every reading with seven fingers or more.

`baldur-touch-charger=1`, or live `sysctl debug.baldur_touch_charger=1` (Y700 menu, "Try Out"), tells it after each start of its firmware and at each change, until it
has been taken (`TouchCharger.h`). `sysctl debug.baldur_touch_state` ends with what it knows. Off until somebody has used the screen with it, with a charger and without.
