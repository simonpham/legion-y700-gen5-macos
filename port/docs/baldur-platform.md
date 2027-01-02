# baldur-platform: battery, buttons, restart, SysCfg, thermal levels, software ACM for macOS on the Y700 Gen 5

Status 2026-12-22: **battery, restart, SysCfg and the thermal service work on the tablet at level 2**; the buttons' HID device is published, the keys are not
confirmed one by one. The software ACM has not been tried. The rest of this page was written before that test. Package `package/BaldurPlatform`, archive `libBaldurPlatform.a`. Sources, licences and changes:
`UPSTREAM` in the package (BSD-2-Clause-Patent, mostly from UniXNU-iceland). Firmware: none. User space: nothing to install.

## Boot arguments

`baldur-platform=<level>` sets every function but the ACM; a function's own argument wins. 0 or absent: no thread, no log, nothing.

| argument | 1 | 2 |
|---|---|---|
| `baldur-poweroff` | logs the stages of a restart and how long each took | own handler, flash cache and log written, limits per stage |
| `baldur-battery` | maps the shared memory, logs what is there, writes nothing | attaches to the SOCCP, publishes `AppleSmartBattery` |
| `baldur-buttons` | logs the key presses | HID device with power, volume up, volume down |
| `baldur-syscfg` | logs only | publishes `AppleDiagnosticDataAccessReadOnly` |
| `baldur-thermal` | logs only | `mTPL` for thermalmonitord, `Thermal_Level_Warning` for powerd |
| `baldur-hang` | reads what a hang leads to (only by its own word) | a hang restarts the tablet, see "After a hang" |
| `baldur-hyplog` | the hypervisor's own log in ours (only by its own word): its last lines at the start, then what is new after the SOCCP reports a crash, ten times a second for ten seconds | the same, and once a second all the time (tests) |
| `baldur-bell` | the sound processor and the battery's chip ring a doorbell, see "The doorbell" | the same |

Extra: `baldur-poweroff-wait=<s>` (limit of the file system stage, default 120; 0: no limit is enforced in any stage). Upstream's `icesyscfg=0`,
`icethermal=0` and `icethermal_iopm=0` still switch those parts off. `acm=1..3`: see below, **not to be set today**.

**The connectors before a restart (`baldur-leave-ports=1`, live `debug.baldur_leave_ports=1`; off by default, written on 2 January 2027, not run on a tablet
yet).** A restart resets the processor's chip, not the chips around it. MiaM1ku's port had a tablet of this model whose bottom connector was dead in Android after a
restart from macOS with a dock in it, and only switching the tablet fully off (shipping mode, then a charger) brought it back; giving the connector back before the
restart cured it there (its issue 91). With the switch on, this port does the same while the drivers still work (`givePortsBack` in `BaldurPowerOff.cpp`, 4 s at most):
the monitor driver takes its link, the side wires' switch and the PHY down (`baldur_dp_leave`), the USB driver stops the controller and puts the switch of the USB 2
lines back as found (`baldur_usb_leave`), both by the way they take before a sleep. The line in the log is `connectors: the monitor's wires given back, USB given
back, after N ms`. With `baldur-typec=1` the power firmware is also told to send no more notices about the connectors, whatever this switch says. A restart after
a crash gives nothing back.

**The hypervisor's log (`baldur-hyplog`, `SecureLog.h`).** Gunyah notes what it refuses and what fails below the system. Android shows the same memory as
`/proc/tzdbg/hyp_log`; after a restart it begins anew, so it says something about a stop only while the stop happens. Its place and size stand in two words
of the shared memory at 0x14680b30 and are believed only if they point into the hypervisor's reserved memory. It is only read.

**What the log of a panic holds.** The kernel's messages, the panic's own text, and since 2026-12-28 two things more:

- `[last] -57ms video stage 13 0`: the drivers' last 256 steps, the newest at the end, with the milliseconds before the panic and two hex numbers.
  A driver leaves one with `baldur_trail("text", a, b)` (`BaldurQcom/Trail.h`). It costs three words in memory, needs no lock and no allowance of the log.
  For steps that touch what others share, not for what happens more than a hundred times a second.
- `[cores] 0 in ce for 112ms, 1 left 1b 3ms ago, …`: the last interrupt of each core, its number in hex (UniXNU patch 0007). "in" for long: that core hangs
  in the handler, whichever core failed. 1b timer, 0 another core, ce video decoder, a5 USB, 378 touch, 26b Bluetooth.
- `[stack] core 1 in 0: …`: the callers on every core, whoever failed, newest first; "in 0" is the stack of an interrupt that has not ended, the line without
  it the thread that core runs. The first one or two may be old. `python3 -I tools/crash-names.py LOG/msgbuf.txt logs/symbols/kernel-buildN` gives the names,
  of the lock in a "Ticket spinlock" message as well (kernel patch 0144).
- `[callers] fffffff0…`: the call chain of the code that failed. Kernel patch 0136 hands over its frame, and makes a bus error (external abort) print its
  registers as every other fault does. On 2026-12-28 the first film took the tablet down, and the log said only `esr 0x96001610`: a refused read by nobody
  in particular.

If the battery's processor (SOCCP) crashes, its own crash note is logged at that moment, not only at the next start.

## Restart and shut-down

`BootReset.c` already installs a platform handler that makes the right PSCI calls (`[power] platform handler installed off=1 reset=1` in every
log). None of the logs up to m3-log17 contains an attempt to restart or shut down, so what fails today is not known. Found by reading: that
handler writes neither the flash cache nor our log before the PSCI call; no stage of the way there has a limit that ends in a restart; XNU's
own limit (30 s for the devices) ends in a panic, which `panic-hold=1` then holds for 10 s.

What this driver does: it stands in front of that handler. Restart: `SYSTEM_RESET`. Shut-down: `SYSTEM_OFF`; if the firmware returns from it,
`SYSTEM_RESET`; if that returns too, the hypervisor's watchdog is no longer served and resets the tablet. Before the call, the flash cache and the
log are written (at most 8 s). Limits: processes 60 s after launchd began (then `reboot_kernel()`), file systems 120 s, devices 10 s. A panic goes
to the old handler unchanged.

- A shut-down whose processes or file systems hang ends as a **restart**: XNU says only at the device stage which of the two it is.
  `experiments/kernel/baldur-shutdown.patch` (optional, not used) tells the driver earlier and cuts XNU's wait for busy drivers from 30 to 5 s.
- With a charger attached, Android's boot loader may show its charging screen after a shut-down. That is firmware behaviour.
- `panic-hold=1` keeps a panic on the screen for 10 s, then the tablet restarts (`PanicEnd.h`). It was a minute until 28 December 2026, but the watchdog is
  no longer served once a panic is recorded and bit after 20 to 30 s, into the crash-dump mode. With `baldur-hang=2` there is no waiting: record, restart. With `baldur-lab=<s>` (nobody
  there) a panic restarts right after the log is written, without XNU's debugger in between. The hold begins at XNU's first call into the platform, before `panic(cpu …)` and
  the backtrace are printed.

## After a hang (`baldur-hang=2`, in everyday use)

On 28 December 2026 the tablet hung twice, and both times it ended black in Qualcomm's crash-dump mode (USB 05c6:900E), which only a long press of the power
key leaves. Whether the chip restarts or waits there is a setting: bits 4 and 5 of the word at `0x1fd9000` (live device tree: `qcom,dload-mode`; our UEFI's
`DloadCookieAddr`, value `0x10`, the dump of the whole memory). Linux clears them at every start and switches the watchdog's debug stop off as well; its commit
79cb2cb8d89b says that it takes both. This port did neither.

**With the word every crash of a tablet awake has come back by itself, 14 of 14 by the time it was counted** (28 December): a panic within a minute, a bus that stands still after
two to three. It does not help a deep sleep that never ends.

`HangRestart.h` does the same by the same calls to the secure world, as the first step of the early start, before any driver. It never touches the word
directly. `debug.baldur_hang` tells the result: 3 is a restart. After one the tablet starts Android, because slot a's only try is used up.

What it cannot help against: a hang in our UEFI, before the kernel. And that a cleared word is enough on this tablet is not proven until a real hang has shown it:
`baldur-hang-test=1` (nobody serves the hypervisor's watchdog), then `=2` (the bus stops), each after `baldur-hang-after=<s>`, with the owner beside the tablet.

## Battery

The SOCCP (always-on processor) charges the tablet by itself. The driver attaches to the running SOCCP as Android does (SMP2P item, ping, GLINK,
channel `PMIC_RTR_SOCCP_APPS`) and only asks: battery properties (0x30), USB properties (0x32), "tell me about changes" (0x04), all to owner 32778.
It sets nothing but the charge limit (`baldur-charge=2`) and, switched on, the charge current of a warm battery (below); nothing talks to the USB-PD owners. Charging, its limits (Android keeps 70/80 % thresholds) and the USB-PD contract
stay as the firmware has them. Readings every 20 s and within about a second of a change; macOS sees percent, mAh, mV, mA, temperature, cycles, health
and the adapter. If the SOCCP falls silent, macOS keeps the last readings.

**Charging a warm battery.** Stopping at a hot battery is the SOCCP's own doing and the same under both systems. Lowering the current step by step is done by Android's
thermal-engine (12.4 A down to 0.5 A, property 10, message 0x31); macOS did not do it. `sysctl debug.baldur_charge_heat` (at the start: `baldur-charge-heat`) `=2` lowers the
current by the battery's temperature, by the lower of the two sets of steps the port's author saw in 38 Android starts: 8 A from 29 C, 6 A from 30.5, 4 A from 33.5, 3 A
from 34.5, 0.5 A from 41 C. `=1` only reads and logs what the SOCCP allows, `=0`, the default, does nothing. It never stops charging and never asks for more than Android's
first step; switched off, or before macOS goes, it sets that first step again. Taken over from the author's branch (2026-12-26) with the sysctl and the way back added. Host
tests pass; it has not run on a tablet yet. Not known: whether the firmware takes up charging again by itself after a time at 0.5 A.

An empty battery (`BaldurEmpty.h`): a Mac writes its memory to the disk then and goes off, which this tablet cannot, so the supply just broke off. With `baldur-empty=2`
(sysctl `debug.baldur_empty`) the tablet shuts down in order when the firmware has said for a minute "1 % or less, no charger": the programs are ended, the disks unmounted.
`=1`, the default until it has been tried on the tablet, only logs it. To try it: unplug, then `sysctl debug.baldur_empty_at=100 debug.baldur_empty=2`. The driver also sets
`AtCriticalLevel` at 2 %; what macOS makes of that is not known.

A closed tablet sleeps half an hour at a time and is awake for two seconds in between, and the clock of its drivers stands still while it sleeps. So the sleep driver tells
the battery's thread after each sleep (`baldur_battery_slept()`), which then reads everything anew, and asks it before the next one (`baldur_platform_stays()`): once the
battery was read as empty no sleep begins until the minute is over, nor while macOS is going down. Before 2 January 2027 the battery was read two or three times in a whole
night, the minute never ended, and after waking the charge was up to 20 s old.

Not covered: charging
follows macOS's own Battery > Charge Limit setting through the SMC key CHLS (`baldur-charge=2`), and `baldur-charge-limit=<percent>` (55..100, or the
sysctl `debug.baldur_charge_limit`) holds a limit of its own while macOS asks for none; the firmware keeps the thresholds itself (build 87, not yet seen
on the tablet: nobody has switched the macOS setting on there yet).

Before a restart or shut-down the channel to the SOCCP is closed. Android's `battery_chg_reboot_notify` also tells it that the system goes (owner 32778,
notice 0x47, 16 bytes); here only with `baldur-battery-ending=1`, because that notice does harm. The power chips keep a log of their own
(`/sys/kernel/debug/ipc_logging/pmic_pon/log` in Android, debugfs has to be mounted). After an ordinary restart of Android, which sends the notice, it
shows: hard reset, start, then up to three times `FAULT ... UVLO` and a start by `SMPL` (the supply was gone for a moment). After a reset without the
notice (`echo b > /proc/sysrq-trigger`): hard reset, start, nothing else. Seen on 2026-12-23 after all three ordinary restarts looked at, and not after the one without. Two things follow:

- `adb reboot bootloader` often ends in Android: the restart reason is lost together with the supply. `tools/to-fastboot.sh` writes the reason where
  Android's driver does and resets without the notice; it was in fastboot after 15 s, at the first try.
- The one restart of macOS that sent the notice (test 52) ended in Android's charging screen, where only the power key helps. We
  had not seen that after a restart of macOS before. That the notice was the cause is likely, not proved.
- **2026-12-24, test 55: the same without the notice.** macOS had ended cleanly after 948 s and restarted without telling the SOCCP. The power chips' log still shows
  `FAULT ... UVLO` three times with a start by `SMPL` after each, and the tablet was in the charging screen again; for the owner it vibrated, lit up and went dark every few
  seconds. The battery was at 100 % on a charger. So the notice is not the only cause. Not proved: with a full battery the charger alone feeds the system, and the hard reset
  interrupts it. To try: PSCI `SYSTEM_RESET2` (a warm reset, the supplies stay on). Until then holding the power key for some three seconds starts Android.

**Android hanging at its logo afterwards** (tests 26, 27, 49, 50): the SOCCP answers Android for about three seconds after the start, then no more; the
battery, thermal and health services, UCSI and the QRTR name service wait for it, and SurfaceFlinger waits for them. In all four a USB hub was
connected at the short edge; without it (more than 20 starts) it never happened; once (test 33) the hub was there and Android started. After test 50 the
second start hung too, so a restart alone is no cure. Not known: whether Android does the same with the hub when no macOS ran before.
`tools/android-stuck.sh` saves who waits for whom.

**One owner:** a second driver that attaches to the SOCCP's GLINK edge (UCSI, USB-PD) would break both. It has to go through this one.

## Buttons

Power and volume down come from the PMIC's power-on block (read through the arbiter's observer channel, never written), volume up from TLMM gpio101.
Polled 20 to 50 times a second. A short power press is stretched to 420 ms, because loginwindow ignores shorter ones (upstream's finding). It should at
most turn the display off or lock. **A press longer than about 1.25 s opens macOS's own window with Restart, Sleep and Shut Down** (seen in macOS's log
in test 45). For that `tune.sh` once sets loginwindow's preference `PowerButtonSleepsSystem` to no; with yes, as on a laptop, the window comes after 2.4 s
and an earlier release asks for sleep. `baldur-power-report=<ms>` (420 to 3000) sets how long macOS sees a press at least. Sleep stays impossible (`sleep-disabled = 1`, no
wake source). The PMIC's own long-press reset is not touched.

**Power and volume down together, let go within 0.9 s: a picture of the screen** (`baldur-key-picture=1`, `debug.baldur_key_picture`, off by default; in Y700.app:
"Try Out"). `KeyPair.h` stands between the debounced keys and `PowerKey.h`: together means within 150 ms of each other, Android's number, so volume down
alone acts that much later, or when it is let go. Both held on stay what they were: macOS's window, and after that the chip's own restart. In the dark the keys
keep their own work. The driver only counts (`BaldurPictures` at the backlight's service, and a message to whoever listens there); the on-screen keyboard
(`osk/baldur-osk.m`) types Shift, Command and 3, so the shortcut, the folder and the sound stay the ones of System Settings. Not on the lock screen. Without a
finger, as root: `sudo /Applications/Y700.app/Contents/MacOS/Y700 --tell BaldurPictureKeys 300` (any other program is refused: a picture shows what others have on the screen). The idea is yzddmr6's (onepluspad-2pro-macos 99d2b9a). Tests: `BaldurPlatform/key_pair`.

## The doorbell (`baldur-bell=1`, on)

The chip's processors talk through shared memory and ring each other when they have put something there (the maker's name is IPCC, `qcom,ipcc@1106000`, one
interrupt, line 278, for all of them). Our drivers rang, but nobody listened: the sound thread looked 481 times a second while a stream ran, the battery's
20 times a second (`debug.baldur_wakers`, 29 December). With the word on they rest until the other side rings.

- `BaldurBell.cpp` owns the interrupt. A driver asks for the signals of one processor with `baldur_bell_listen(client, signals, &news)` and rests on that counter
  (`package/Nap.h`). The rules are in `Bells.h` (`tests/bells.cpp`).
- Nobody relies on a bell that has never rung: until the first ring the threads look as often as without it. After that they still look now and then: the sound
  thread every 20 ms while it plays, which is less than what it has queued, the battery's every second. So a lost ring costs time, not sound.
- A ring that nobody asked for is switched off at the first time. Before a restart everything of ours is switched off again.
- `sysctl debug.baldur_bells`: how often each processor has rung (3 sound, 13 battery).

## One command at a time to the power chips

Eight drivers read or write the PMICs through the arbiter: keys, clock, cameras, USB, torch, Wi-Fi and Bluetooth power, the sleep code and the test tool. Each peripheral
has channels of its own, so all of them went ahead without asking anybody. But one engine stands behind all channels: a command that comes while another one is under way
is dropped, and every channel shows the engine's last answer. So now and then a camera did not start ("its pins are not free") and a supply was "type 10", a pin's type.
Lenovo's own driver (`spmi-pmic-arb.ko` in this tablet's `vendor_boot_b`, read as code) takes one lock with interrupts off, from the command until the answer has been
fetched, and reads once. `package/BaldurQcom/PmicBus.h` does the same and is the only place that sends a command. The log says how often a driver had to wait
(`buttons: N commands to the power chips had to wait for another driver's`). Cameras and torch still read twice, until a run without a difference
(`PMIC ...: 10, then 80`) has shown that they need not. Found independently by MiaM1ku's port for the same arbiter.

## SysCfg and thermal levels

SysCfg: 24 bytes 0xff, "nothing recorded". Without the service each sandboxed process that uses MobileGestalt waits 5 s (says upstream; not measured
here). It only helps processes that start after it. Thermal: CPU 90 / 105 / 112 C and battery 41 / 45 / 51 C give moderate / heavy / trapping. It only
reports; warnings to powerd stop at 10, because 100 and more put a Mac to sleep.

## Software ACM (administrator password dialogs)

**Recommendation: leave it off.** The kernel contains Apple's own `AppleCredentialManager`, put there on purpose by UniXNU's OS profile, and
`acm_fastsim=1` runs Apple's software dispatcher in it: m3-log17 has `isFastSim = YES`, `ready=YES`, and clients open it. On onepluspad-2pro exactly
that fixed the administrator dialogs. No log shows a failing dialog here; try one first.

Only if it fails: `[os_overrides."macos-27.3-26C5035r".kernel.prelink] extra_args = ["--root", "!com.apple.driver.AppleCredentialManager"]` and
`acm=3` in place of `acm_fastsim=1`. No linked kext imports from Apple's kext, and neither AppleKeyStoreState nor BaldurMacos27Services mentions it; its
sysctl `security.mac.acm.root_pivot_occurred` and the TRM service go with it. While Apple's kext is there, `acm=…` does nothing but log
`NOT started (-16)`. The replacement never says that a policy is satisfied and refuses unknown commands. Like upstream, it does not check
entitlements: any process that may open the service can make contexts.

## Board differences

| what | iceland (OPD2513) | TB323FU | live.dts |
|---|---|---|---|
| PON 0x1300 bit 6 (resin) | volume up | **volume down** | `pon_hlos@1300/resin`, code 0x72 (line 10010) |
| PON 0x1300 bit 7 | power | the same | `pwrkey`, code 0x74 (10004) |
| third key | volume down, pmh0101 gpio6 | **volume up, TLMM gpio101**, low when pressed, pull-up | `gpio_keys/vol_up` (39255), `key-vol-up-default-state` (5790) |
| SPMI arbiter | v8, core 0x0c400000, map 0x0c403000, owner 0x0c42a000, observer 0x0c4c0000 | the same | `arbiter@c400000` (9842) |
| SMEM, its mutex | 0x81d00000 + 2 MiB, TCSR mutex 3 at 0x01f43000 | the same | `smem_region@81d00000` (436), `syscon@1f40000` (912) |
| doorbell | IPCC 0x01106000, client 13, signals 0 (GLINK) and 2 (SMP2P) | the same | `ipcc@1106000` (892), `remoteproc-soccp@a3380000` (11702) |
| SMP2P | items 617 in, 616 out, ping bit 8, pong bit 9, host 19 | the same | `smp2p-soccp` (1170) |
| battery | 12140 mAh | 9000 mAh, one voltage of up to 4.5 V | Android's power_supply |

## Tests on the Mac

The host tests (`experiments/platform-tests/run.sh battery|buttons|poweroff`) build the real source files against models, with the address and undefined-behaviour
sanitizers; then `host/build/<name> <scenario>`. Battery: 16 scenarios with a made-up SOCCP (among them: silent, crashing, small FIFOs, unread messages of
the boot loader); each fails if anything but a question is sent. Buttons: 6. Power-off: 14. `acm/tests/minimal_acm_host_test.c`: upstream's test,
extended. These tests check the logic, not the hardware facts.

## A cover with a magnet (`baldur-cover=1`, `debug.baldur_cover`, off by default)

On the glass: dark, and touches count for nothing. Taken off: lit, whoever had made it dark, and macOS is woken if it had turned its display off. The same
place decides as for the power key (`BaldurScreen.cpp`), so a dark tablet saves the same; it is no system sleep. In Y700.app: "Try Out".

- **Who reads the sensor.** A ROHM BU52053NVX on pin 65, and that pin belongs to the audio DSP's sensor hub (`kaanapali_bu52053nvx_0.json`; the kernel's device
  tree does not know it). So the hub is asked, as Android does it: sensor type `hall`, a third client of `BaldurSensors` (port 0x4e03) beside the accelerometer and
  the light sensor, also while the panel is dark. It speaks only when the magnet comes or goes: message 770 of Qualcomm's `sns_hall.proto` (qualcomm/sensinghub,
  BSD-3-Clause), far 0 or near 1, and a status; one of status 0 the sensor does not trust itself and is only logged.
- **It must never take the panel away.** The power key lights the panel under a cover too. "Near" counts only after "far" was seen, so a sensor that is the wrong
  way round or sticks has no say. The switch turned off under a cover lights the panel.
- **A keyboard in the bag** wakes macOS but not the panel, unlike after the power key.
- **With a monitor** and `baldur-lid=1` it is a closed lid like the power key, see below.
- In the log: `hub, magnet: magnet sensor found`, `magnet: near, status 3`, `screen: off by the cover`. `ioreg -p IODeviceTree -n chosen`, `baldur-sensors`: `magnet far, status 3, 1 values`.
- Tests: `BaldurPlatform/screen` (with two threads for the switch and the sensor at the same moment), `BaldurSensors` (the message, and the whole driver against a
  made-up DSP). **On the tablet (`cover1`, 29 December):** the hub knows the sensor and says "far" right after the switch is turned on. Not seen yet: the status it
  gives, a magnet, and where in the case the sensor sits.

## The power key as a lid (`baldur-lid=<n>`, `debug.baldur_lid`, 2 on this board)

**1, with a monitor:** a short press makes the tablet a Mac with a closed lid: its display leaves the desktop, windows and pointer go to the monitor, work
goes on. The next press opens it. **2, always:** without a monitor macOS puts its display to sleep, locks as the owner has set it (System Settings, Lock
Screen) and stops drawing. A cover with a magnet does the same. `BaldurScreen.cpp` decides, `BaldurLid.cpp` tells macOS the way a MacBook's lid sensor does:
`IOPMrootDomain` -> `AppleClamshellState` -> `powerd` -> the window server.

- **What 2 needs besides the kernel:** a MacBook goes to sleep as a whole when its lid closes. Here that is locked out, and then macOS leaves its display on
  (seen on 29 December: the lid closed, WindowServer drawing on). `Y700.app` hears the power manager's own message about the lid and asks for the display's
  sleep (`BaldurDesktop/menu/LidRest.h`, `pmset displaysleepnow`); opened, or with a monitor plugged in, it says that somebody is there. Woken while closed, by
  a message or a keyboard in the bag, the display sleeps again after ten seconds. Test: `BaldurDesktop/lid_rest`.
- **Nobody touches the tablet, without a press** (`BaldurDesktop/menu/IdleRest.h`): after the minutes chosen in Y700.app ("Screen Off When Idle", 5) only the panel
  goes dark; macOS does not lock, and a touch brings everything back at once. Five minutes later macOS's display sleeps as well, as with the lid closed. Until
  29 December that second step was missing, and the tablet drew for nobody at 770 mW all night. A film, a call or a monitor keeps macOS's display on. Off in the
  same menu, "5 min Later Rest Like a Closed Lid". Test: `BaldurDesktop/idle_rest`.
- **And sleep, if the owner wants it** (2 January 2027, not run on a tablet yet): "30 min Later Sleep, on Battery" in the same menu, off until chosen. Half an hour after
  the panel went dark Y700.app says so (`BaldurLeft`), the tablet closes as by its power key (`baldur_screen_left`), and the sleep of a closed tablet follows
  (baldur-sleep.md). Only the power key wakes it then, no touch; that is why nobody gets it unasked. On the cable, with a monitor, or while a program keeps macOS
  awake (a download, a film, `caffeinate`; `pmset -g assertions` names it) it stays as it is, and the app's log says why. A touch that comes first wins.
- **Why 2:** dark by the key alone, macOS goes on drawing at 120 pictures a second behind a dark panel. Measured on 29 December, quiet: 607 wake-ups a second
  (WindowServer 206), 610 mW. With macOS's own display sleep: 163 (WindowServer none), 472 mW.
- **No sleep by it.** The same message can put the system to sleep. Before every closing the root domain hears `kIOPMDisableClamshell`; afterwards
  `AppleClamshellCausesSleep` is read, and if it is not No the lid is opened again. Without `baldur-sleep` the device tree's `sleep-disabled` refuses it anyway.
- **The cable is pulled while closed:** with 1 the lid opens, so that macOS has a display; with 2 it stays closed. The tablet stays dark, as the key left it.
- **While closed, with a monitor, the tablet's display says nothing about anybody being there**, macOS turned it off because of the lid. Whether the monitor
  may sleep (`baldur-dp-rest`) then goes by the monitor's own black picture. Without a monitor it does say so, and the next press also wakes macOS.
- **On the tablet (`lid3`, 29 December):** a press, and within a second the display sleeps and the session is locked; woken by a program, asleep again after ten
  seconds; the next press lights it within a second, Wi-Fi there all the time.
- Test: `BaldurPlatform/screen`. In the log: `lid: closed, macOS knows`.
