# baldur-idle: idle cores in retention, the GPU on a dark panel, clocks that follow the work, a system sleep

Status 2 January 2027: retention (`baldur-cpuidle=3`), the clocks by load (`baldur-cpu-load=2`) and the sleep of a closed tablet are in everyday use; the sleep has a page of
its own, baldur-sleep.md. Never use level 4. Package `package/BaldurIdle`, archive `libBaldurIdle.a`
(`scripts/build-baldur-idle.py`). Sources and licences: `UPSTREAM` in the package. Firmware: none. User space: nothing.
Kernel patches, both in the series: `0115-baldur-cpuidle-hook` (needed for the idle states) and `0130-baldur-s2idle` (only for the sleep). The archive
links without them.

## What the chip offers

| state | PSCI number | entry / exit / pays after (us) | live.dts | here |
|---|---|---|---|---|
| WFI | - | - | - | today, levels 0 and 1 |
| "ret" (C4), cpu0-5 | 0x00000004 | 93 / 129 / 560 | 316-325 | levels 2 and 3 |
| "ret" (C4), cpu6-7 | 0x00000004 | 172 / 130 / 686 | 327-336 | levels 2 and 3 |
| cluster, "ret-pll-off" (CL5) | 0x01000054 | 2150 / 1983 / 9144 | 337- | level 4 |
| whole system (SS3) | 0x0200c354 | 2800 / 4400 / 10150 | after CL5 | in a sleep only |

- There is **one** state below WFI for a core. It is retention: registers, caches, timer and interrupt controller stay, `CPU_SUSPEND` returns like
  a function. So nothing has to be saved, and levels 2 and 3 differ only in when they use it.
- Android on this tablet (354 s after its start, read on 2026-12-23) had spent 71 to 84 % of every core's time in that state, with no request counted as
  rejected. Its GPU driver has IFPC on (counter 0x28b0b) and an idle timer of 80 ms.
- **CL5 and SS3 at run time reset this tablet.** joonhoekim found it under Linux: cpu0-4 do not come back, about 1.5 silent resets an hour, and no
  saving that could be measured (658 / 659 / 621 mW). Level 4 therefore needs a second boot argument and should stay off.

## Boot arguments

| argument | meaning |
|---|---|
| `baldur-cpuidle=0` or absent | nothing: no hook, no thread, no log; `cpu_idle` runs its own `wfi` behind one check for NULL |
| `=1` | the WFI, timed; PSCI's answers; what level 2 would have done |
| `=2` | retention when the core's timer is far enough away and its last idles were long enough; panel lit and a touch within the last second: WFI |
| `=3` | also when only the timer promises it: first WFI for as long as retention needs to pay, then retention |
| `=4` with `baldur-cpuidle-cluster=1` | as 3, and CL5 on a dark panel. Dangerous, see above |
| `baldur-cpuidle-lit=<us>` | longest wake-up on a lit panel (500) |
| `baldur-cpuidle-touch=<ms>` | only WFI for so long after a touch (1000) |
| `baldur-cpuidle-ab=<s>` | level 1 and the wanted level in turns, each with the battery's power in the log (at least 20; use 60 or more) |
| `baldur-gpuidle=1` | panel dark for 2 s: a GPU without work rests at its lowest clock without a memory vote (`iceland_gpu_sleep`). A job ends the rest before it runs, and a quarter of a second without work brings it back (`package/adreno840/DarkRest.h`; `sysctl debug.baldur_gpu_clock` counts them). **Never let a job run without that vote:** a game started on a dark panel stopped the tablet within 12 s, the sound processor first, then Wi-Fi, then everything (30 December 2026) |
| `baldur-sleep=0` or absent | nothing; macOS stays forbidden to sleep |
| `baldur-sleep=1` | the board alone, only with `-test` or `-dark`: all cores stand still, macOS and its drivers are not told |
| `baldur-sleep=2` / `3` | macOS may sleep; its cores wait in WFI / in retention |
| `baldur-sleep-max=<s>` | wakes by itself (0: only by the power key). Default 30 with `-test`, 45 with `baldur-sensors=2`, else 120 |
| `baldur-sleep-test=<s>` | sleeps by itself, so long after the driver's start; at level 1 first in WFI, from the second time in retention |
| `baldur-sleep-count=<n>`, `baldur-sleep-gap=<s>` | so many times (1), so far apart (60) |
| `baldur-sleep-deep=1` | needs `baldur-cpuidle`. The firmware is told that the system coordinates the cores; in a sleep the last core then asks for the chip's own deepest state (SS3): at level 1 from the fifth sleep of a test on, with `baldur-sleep-line=1`, at level 3 always. In everyday use since 1 January 2027 |
| `baldur-sleep-weigh=1` | level 1 in a test, best with `baldur-sleep-max=40`: the tablet runs on its battery for as long as the test takes, cable or not, and the battery's own charge counter is read before and after each sleep, and around the same time awake with the screen dark. The log ends with what each kind took: `weighed: ...` On 29 December, eight sleeps of 41 s: awake and dark 994 mW, asleep in retention about 1,400 (three sleeps, one of them odd), **in the chip's deepest state 380 mW** (four sleeps, 170 s; one step of the battery's counter is 95 mW there). That image still timed the sleeps by the clock that stands still, so its own lines are wrong |
| `baldur-sleep-lists=1` | needs `baldur-sleep-deep`. The power controller's sleeping and waking lists carry our bus requests, unchanged; `=2` to `=4`: once that is proven, more and more of them go while asleep, at 4 the main supply's last ones (docs/baldur-sleep.md) |
| `baldur-sleep-storage=1`, `=2`, `=3`, `=4` | needs `baldur-sleep-deep`. While all cores stand still the storage's link and clocks rest; `=2`: its power domains too; `=3`: and the crystal's clock for its PHY; `=4`: and its chip is told to sleep |
| `baldur-sleep-votes=<1 to 15>` | needs `baldur-sleep-lists=4`. The last core takes back clock votes of whoever rests: 1 the serial blocks', 2 the radio's link's, 4 the graphics block's, 8 the boot program's (docs/baldur-sleep.md); live `debug.baldur_sleep_votes` |
| `armcpu-idle-latency-us=<n>` | how long a core needs to leave idle, told to the kernel when the cores are registered; `sysctl debug.baldur_idle_latency` (kernel patch 0141) changes it while macOS runs, 0 to 200. **Without it every short delay of a driver sleeps**: `IODelay(1)` sets a timer, switches the thread out and wakes a core again, because XNU spins only through a delay shorter than this. On 29 December the touch driver, which waits for its bus that way, was woken 3,591 times a second. The other side of it: an idle core's timer is set earlier by as much, and the rest is waited out awake |
| no word needed | `sysctl debug.baldur_woke`: which interrupt lines ended the waits of all cores, as line:times. The first look starts the counting; before it nothing is counted |
| no word needed | `sysctl debug.baldur_wakers` (kernel patch 0140): the same by name, a line each: `t` threads that an interrupt made run (`program/thread`; a nameless one of the kernel: `+` the function it goes on with, or `@` the places it was called from), `c` functions a timer's thread was called for, `d` functions of drivers' timers, with their addresses in the kernel file |
| `baldur-depth=1` | asks the control processor once, at the start, where it keeps its table of how deep each core, cluster and the whole block rested (docs/baldur-sleep.md). `sysctl debug.baldur_depth` tells it any time; without the word only the whole block's count from the shared memory |
| `baldur-sleep-dark=<s>` | daily use: a tablet closed by its power key or a cover sleeps after so long, unless a sound plays, a monitor is on or something uses the USB port (0: never). `sysctl debug.baldur_sleep_after` changes it while macOS runs, `debug.baldur_sleeps` says how it went. A rest is a row of sleeps of up to `baldur-sleep-max` seconds with a breath of 2 s between them (`SleepDaily.h`); after each start the first four are short, as in a test. 60 in everyday use since 1 January 2027 |

`sysctl debug.baldur_cpuidle=<0..3>` (root) changes the level while macOS runs, also back to 0. The last report is the property `BaldurIdle` of the
platform expert in the IORegistry; the log has three lines a minute, after fifteen reports every ten minutes.

For other drivers (`BaldurIdle.h`): `baldur_idle_touched()` from the touch driver (**without it the touch rule never applies**),
`baldur_idle_panel()` when the panel goes on or off (without it `baldur-gpuidle` looks once a second, ten times a second while parked),
`baldur_idle_hold(true/false)` for hardware that cannot bear the longer wake-up. MiaM1ku has such a hold for USB devices; whether this
tablet needs it is not known.

## System sleep

As Linux's s2idle: macOS stops its drivers, then no core is switched off. Every core but the boot core stands still in a kernel thread of its own with
interrupts masked, in WFI or in the retention state from above; the boot core looks at the power key and the time limit twenty times a second and pings
the watchdog every five seconds. No cluster state, no supply vote, no reset vector: only the clock has to be set back. `mach_absolute_time` stands still
meanwhile, the calendar does not. A core that does not follow within a second ends the sleep before it begins. If the waiting itself hangs, the
watchdog restarts the tablet into Android after 30 s.

The panel goes dark first; the USB host is taken down and started anew (`baldur_usb_sleeps`; without that part level 2 falls back to 1 while
`baldur-usb` is 2 or more). Wi-Fi, Bluetooth, touch, storage and the DSPs keep their power and simply find that time has passed. **The sensor
domain on the audio DSP must not be left alone for about a minute**, hence the limit of 45 s with `baldur-sensors=2` until that is measured here.

What a sleep saves until more is done: the cores, not the chip. The always-on block, CX and the memory sleep only when every driver has withdrawn its
RPMh votes, and none does (GPU: GX held on for ever; display, Wi-Fi, USB, audio DSP: no sleep handling). The log compares the chip's own sleep
counters (`ram@c3f0000`) before and after, which shows it.

## Tests, in this order

1. `baldur-cpuidle=1`. PSCI line, `wakes/s`, `level 2 would retain`. High wake-ups with short lengths mean that polling drivers have to go first.
2. `baldur-cpuidle=2 baldur-cpuidle-ab=60` on battery, screen untouched, ten minutes or more; then touch, scrolling, sound, Wi-Fi, a USB keyboard.
3. The same with `=3`.
4. `baldur-gpuidle=1`, panel off and on several times.
5. The sleep, each step only after the one before: `baldur-sleep=1 baldur-sleep-test=90 baldur-sleep-count=3 baldur-sleep-gap=30 baldur-sleep-max=20`;
   then `baldur-sleep=2` with `baldur-usb=0`; then with USB; then the key before the limit; then `=3`. What the log has to show: [baldur-sleep.md](baldur-sleep.md).

## Missing

- Polling threads (touch 8 ms lit and 40 ms dark, buttons 20 to 50 ms, GPU clock 8 and 24 ms, battery) should become interrupts. mzakamin's port gained more
  from that than from any state.

No longer missing: the GPU loses its power in the dark ("GPU sleep" in [baldur-gpu-display.md](baldur-gpu-display.md)), and the panel with its controller sleeps
("The panel in the dark" below).

## Clocks that follow the work

Until 2026-12-23 `BaldurPower` held both clusters at the highest level that temperature and battery allowed, also with the cores 90 % idle: 2.9 and
3.9 GHz, and a resting chip of 60 C and more. `BaldurPower/LoadPolicy.h` (host test `BaldurPower/tests/load_policy.cpp`) now chooses the level 50 times a
second from the busiest core of each cluster, with the idle times this package counts (so `baldur-cpuidle` must be 1 or more): up at once, down after
100 ms of less. A finger within the last second holds 78 % of the top level, 30 pictures a second or more hold 58 %. The temperature rules stay above it:
`BaldurPower/HeatLimit.h` (host test `tests/heat_limit.cpp`) alone knows at which temperature a cluster gives levels back, 93 °C in the processors, 42 and 44.5 °C
in the battery.

| argument | meaning |
|---|---|
| `baldur-cpu-load=0`, `1`, `2` | the highest level allowed, the same and count, by the work. `sysctl debug.baldur_cpu_load` changes it while macOS runs |
| `baldur-cpu-ab=<s>` | by the work and at the limit in turns; a line `BALDUR Load:` for each turn with clocks, temperatures and the battery's power |
| `baldur-cpu-boost=1`, sysctl `debug.baldur_cpu_boost` | while a finger is on the glass (last second) or pictures keep coming (from the first picture after a pause of 100 ms, `baldur_cpu_moved` from the display driver), both clusters take the highest level the temperature allows and the memory its top rung. `sysctl debug.baldur_cpu_boost` changes it. An experiment after round 67 (docs/performance.md): the clocks held high all the time took the small late pictures away; this does the same only while something moves |
| `baldur-cpu-chase=1`, sysctl `debug.baldur_cpu_chase` | higher clocks for as long as they make more pictures (`PictureChase.h`): while pictures come more slowly than the panel could show them, the highest clock is tried for half a second; if it helps, down again step by step for as long as they stay as many; if not, the next try waits twice as long (1 s to 64 s). The everyday setting since 2026-12-30: a real game went from 72 to 96 pictures a second at a graphics clock of 902 MHz, at 826 MHz from 70 to 88, for the same power (8.8 and 8.6 W). With a film of 60 pictures it tries, finds nothing and rests; a scrolling page never asks for it. 0 off, 2 to 6: its steps 1 to 5 (45, 58, 72, 86, 100 % of the top) for as long as pictures come, for measuring. **It stands back while the heat holds the clocks down**, that is from a battery of 44.5 °C on until it is below 43.5 °C (at 42 °C the clocks lose their top fifth, and a game keeps its help below that), and when the processors had to give back as much as a warm battery takes (22 %) until they have it again; then it waits 4 s, and twice as long each time its own clocks made them hot again. On 30 December it had kept 45 % of the clocks for the App Store's animations with the battery over 44 °C. A game loses its extra pictures there too. The steps 2 to 6 do not stand back. `debug.baldur_cpu_pictures` says what it does, and at the end why it stands back A gain counts only if it comes twice (up, back, up again) and is one the processors' share of a picture's time allows; where that share is small nothing is tried. Before that, a lock screen drawing 8.6 pictures a second was held at the highest clocks for minutes (1 January 2027) |
| `baldur-cpu-background=1`, sysctl `debug.baldur_cpu_background` | work nobody waits for (background quality of service: Spotlight's index, backups) lifts a cluster to 1420 MHz at most, as a Mac keeps it on its slow cores; work somebody waits for lifts it as ever. The kernel counts that work for each core (patch 0156), `debug.baldur_cpu_background_ms` shows it. 0 (default) treats all work alike. Measured with `tools/live/bgwork.c` |
| `baldur-cpu-floors=<n>`, sysctl `debug.baldur_cpu_floors` | the clock levels kept however little there is to do, in percent of the top: 0 (default) dark 20, a finger 78, pictures coming 58, still 30; 1: 20 / 50 / 30 / 15, and the memory's rungs 2 and 1 instead of 4 and 3; 2: hardly any (level 1, no memory floor): the clocks follow the work alone. Build 95; measured by lab mode 1750 (the idle desktop's power) |
| `iceland-gpu-burst-busy=<percent>` | the GPU does the same: moving pictures raise its clock only when it is that busy, or after a finger |

Not measured on the tablet yet.

## Heat: what a moving desktop takes

In use this tablet takes 9 to 16 W against 4 W at rest (m3-log12): a finger or pictures in a row hold the GPU at 902 MHz, the memory at full speed and
the processors at 78 % of their top, whatever there is to do. Switches of a running system, all 0 (as always) by default:

| switch | meaning |
|---|---|
| `debug.baldur_cpu_floors` (`baldur-cpu-floors`) | 0 to 2, see above |
| `debug.baldur_gpu_floors` (`baldur-gpu-floors`) | 0: 902 MHz and the memory at full speed while something moves, the top clock from 60 % busy. 1: 646 MHz, memory by need, top from 85 %. 2: 342 MHz, top from 90 % |
| `debug.baldur_gpu_turn` | with `baldur-gpu-turn=2` only: 0 the processors turn the pictures, 1 the GPU |
| `debug.baldur_draw` | read only: milliwatts the tablet takes |

`baldur-lab=1140` with `baldur-pace=1 baldur-gpu-turn=2` compares settings in one start (`cool` in `lab.sh`): the same windows move, and each report has
the power and the late pictures. First run (m3-log13, on the battery, 165 Hz; each figure is one run of about a minute):

| setting (processors, GPU, who turns) | large window | small window | macOS's own animations | large window by a finger | small window by a finger |
|---|---|---|---|---|---|
| 0, 0, processors (as it was) | 13.2 W | 8.2 W | 8.4 W | 118 a second | 165 a second |
| 0, 0, GPU | 11.8 W | 8.6 W | 6.4 W | 111 | 165 |
| 0, 1, GPU | 11.9 W | 7.2 W | 6.1 W | 112 | 165 |
| **1, 0, GPU** | **7.9 W** | **7.6 W** | **6.9 W** | **109** | **165** |

The first row ran right after login, while macOS was still busy starting, so it probably looks worse than it is; the second and the fourth differ in the processors'
floors only. By the program the large window went from 133 to 110 a second between them. The run ended in the fifth of seven settings (223 s each instead of
150), so nothing was measured with both floors lowered; the mode now waits 90 s and compares four, the first one twice. Chosen for every day:
`baldur-gpu-turn=2 baldur-cpu-floors=1`. Back while it runs: `sudo sysctl debug.baldur_cpu_floors=0`.

**Switches by a tap** (`package/BaldurPlatform/BaldurSwitch.h`, `package/BaldurDesktop/menu/TrySwitches.h`): Y700.app, "Try Out" (试用功能), turns on and off what is built
but not proven yet: `baldur_gpu_floors`, `baldur_wifi_ps`, `baldur_dp_rest`, `baldur_lid`, `baldur_cover`, `baldur_charge_heat`. The kernel takes these from
root and from the user whose desktop is on the screen; every start begins with all of them off. Each change leaves a line `BALDUR Switch: NAME 1, was 0` in the log, so watts
before and after can be told apart. What has proven itself becomes the default in its driver and leaves the list, and so does what turned out not to help: `baldur_dp_wait` (compressed pictures wait asleep already)
and `baldur_awdl_resend` (AirDrop is as fast without). `baldur_awdl_slots` and `baldur_gpu_hang_rule` 2 are the default now. Tests: `BaldurPlatform/kernel_switches`, `BaldurDesktop/try_switches`.

**Which part takes how much** (m3-log8, 9, 12, 13, 14: 60 minutes of Load lines, read on 2026-12-27; `tools/watts.py LOG...` makes the table). Taken alone, how often
pictures come explains 70 % of the differences between minutes and the GPU's average clock 54 %: about 4 W with pictures in 0 % of the looks, 12 W at 100 %.
WindowServer took 110 s of processor time in 300 s of everyday use (m3-log14, 750 s to 1050 s) for some 13,400 pictures, about 8 ms each. By an estimate, not
a measurement, that is well under 1 W. Most of it is QuartzCore's own (performance.md, round 81), so fewer pictures save more than cheaper ones.

`baldur-modes=1` is in the everyday settings since then: System Settings, Displays offers 120, 90 and 60 Hz; 165 Hz stays what macOS takes by itself. At 120 Hz
a scrolling page or a moving window draws 27 % fewer pictures. Its watts in motion have not been measured yet. At rest 60 Hz took more than 165, see below.

**The order of a change** (`setTiming`, 28 December 2026). The engines keep new values back until the flush and the end of the picture. A DSI link only does so while
`DSI_TIMING_DB_MODE` (0x1e8) is 1, and takes them at the end of the picture once `DSI_TIMING_FLUSH` (0x1e4) was written; then the hold ends (Qualcomm's `dsi_ctrl_async_timing_update`,
`dsi_ctrl_timing_db_update`). Ours never wrote 0x1e4 and let go at once: for the rest of that picture the link had another length of a line than its engine. At 90 Hz
every frame came late from then on, at 120 Hz too; 120 and 60 Hz have lines of the same length (424 clocks), 165 Hz has 336, and the change from it to 120 went well all the same; 90 Hz
has 616. In the right order (image `lab13`, the same day): 23 changes between the four rates, none refused, no late frame, also while a page scrolled at 90 and at 165 Hz. The host test `panel_scan` imitates a link that is not held and counts the looks at which link and engine disagree.

## Heat: what the idle desktop takes

The owner finds the tablet warm (2026-12-24). Round 70's idle desktop (lab 900's quiet minutes) took 5.9 W with the clusters held at level 15 of 27 by the
"pictures coming" floor (58 %): something repainted at about 16 pictures a second. Lab mode 1750 (`heat96-lab`, build 96) measures the idle desktop in
five stretches of 300 s: as it is, lower floors (`debug.baldur_cpu_floors=1`), hardly any (2), lower floors at 60 Hz, as it is at 60 Hz; with
`baldur-cpuidle=2 baldur-cpuidle-ab=150` the retention state alternates inside each stretch. The power is the battery driver's draw figure
(`baldur_battery_draw`, read every 5 s, averaged over each Load line); the tablet hangs on the USB cable throughout.

Round 73 (first run) is only half usable: macOS put the panel to sleep after a few minutes, so most stretches were measured dark, and the
Load line slows from every 60 s to every 600 s after its 15th line. Round 75 (`heat102-lab`, build 102: `caffeinate` keeps the panel lit,
the Load line stays at one a minute for 40 minutes) measured all five stretches lit, nothing moving (pictures in 0 to 3 % of the looks),
the battery full on the cable, the chip at 40 to 45 C:

| stretch | clock levels (of 27 / 26) | draw |
|---|---|---|
| as it is, 165 Hz | 8.3 to 9.0 / 7.0 to 7.4 | 3.9 to 4.1 W |
| lower floors, 165 Hz | 4.4 to 10.1 / 3.0 to 6.0 | 3.8 to 5.0 W |
| hardly any floor, 165 Hz | 1.3 to 4.3 / 1.0 to 2.9 | 3.85 to 3.9 W |
| lower floors, 60 Hz | 3.0 to 5.7 / 1.8 to 3.8 | 4.2 to 4.75 W |
| as it is, 60 Hz | 6.5 to 8.2 / 4.8 to 7.0 | 4.5 to 4.7 W |

- With nothing moving the ordinary policy already sits at level 8 to 9 of 27: the floors are not what heats the tablet at rest. Taking them
  away changes the draw by less than the noise (0.2 W between lines of the same stretch); the floors stay as they are.
- 60 Hz costs more than 165 Hz at rest, 4.5 against 3.9 W: the panel's 60 Hz mode is no saving on this tablet (the controller or the
  panel's own driver draws more in it). A lower refresh rate is not a lever against the heat.
- Retention (level 2) ran through both rounds without a refusal: 69 to 80 % of the idle time retained, wake-ups 2200 to 3200 a second;
  level 1 against level 2 is inside the noise once the start is over (3.88 against 3.80 W).
- The 5.9 W of round 70 against 3.9 W here: the difference is what moves on the desktop (repaints, the clocks they pull up, the GPU).
  The heat in use is composition and the picture path, not the idle policy; the window-drag work in performance.md is the lever.

## The panel in the dark

Until December 2026 a dark panel only had its light off: the controller read a picture 120 times a second and sent it to a glass nobody saw. `baldur-panelsleep`,
live `debug.baldur_panelsleep`, says how deep it goes two seconds after the light is off (`PanelSleep.h`, in the order of Linux `msm_dsi`; host tests `panel_sleep`, `panel_scan`):

| depth | what rests | on battery, screen dark |
| --- | --- | --- |
| 0 | the light only | 2,860 mW |
| 1 | the glass sleeps, the two timing engines stand still | 2,386 mW |
| 2 | + the clocks of the two links | |
| 3 | + the controller's own clocks. The board's default | 2,076 mW |
| 4 | + both transmitters (DSI PHYs) and the clock generator in them (`PanelSenders.h`) | nothing measurable on 28 December, with the memory still at 3.2 GHz (`baldur-memory-clock.md`); off |
| 5 | + the display's two clock generators, and less voltage for it (`PanelSource.h`, `PanelPower.h`) | the same; off |
| 6 | + the display's way to the memory, the bus `MM0`: small instead of what the boot program asks for (`PanelPower.h`) | in daily use |
| 7 | + the display's whole power domain (`PanelDomain.h`) | not on the tablet yet, off |

The tablet's own device tree rates a transmitter at 98 mA on the 0.88 V supply while it is on and 0.1 mA while it is off, and says that this panel may lose it
(`qcom,panel-allow-phy-poweroff`). In Android's dark clock list both generators are off. The transmitter forgets everything, so its registers are read once, before the
first time off, and written back in Linux's order (`dsi_7nm_phy_enable`, then the generator, then the clock's way out). If its reference or the generator does not
come back, the glass stays asleep, no link's clock is started, and it is tried again every two seconds. With a monitor connected depth 2 is the deepest.

Depth 5 puts the controller's and the bus's clock back to the crystal, stops both generators and asks for level 56 instead of 384 on mmcx and mxc. Android asks for
nothing at all there; 56 keeps the registers, and logic still runs at it from the crystal. The display is one of several that ask for these supplies: the highest need
counts (`BaldurQcom/Sm8750MmVotes.h`), so the cameras and the video core get theirs in the dark as well. All requests of all drivers to the power controller now take
turns (`BaldurQcom/RpmhTurn.h`): USB, Wi-Fi and the display had shared its request slots without asking each other. If a supply or a generator does not answer on the
way up, no clock of the controller is started, and it is tried again every two seconds.

Depth 7 is what Android, Linux and yzddmr6's port do in the dark: all three have the display's power domain (`MDSS` GDSC) off, and all three come back from a sleep in which
the main supply `cx` goes off. We do not, and we do not come back. Whether the one is the reason for the other is what this depth is for. With the domain goes everything
the controller, the links' hosts, the port to the memory and the transmitters were set to. So before it, while the controller's clock still runs, about 4,600 words are read:
the blocks of Linux's own snapshot (`dpu_kms_mdp_snapshot`), and only those that the panel's path names, because this chip has a second domain for a second half of the
controller. Then the port to the memory is halted (VBIF), the bus clocks stop, and the domain is told to collapse. On the way up the domain comes first, then the
controller's clock, then every word is compared: a setting that differs is written again and announced for the next picture, a state is left alone, and a word that this driver
does not know is named in the log (`the display's power was off: … unknown ones differ`). A colour curve or a gamut lives in tables that cannot be read like words: with one
switched on the domain stays on. If the port does not stop or the domain does not go off, the panel sleeps at depth 6; if it does not come on, nothing behind it is touched and
it is asked again.

### Waking up: the picture is not everything

The glass and the touch controller are one chip (NT36523/NT36536). "Sleep out" and "display on" bring the picture back, because the glass keeps its registers. The touch
half does not come back with them. In three logs with several wakes (22, 24, 46) its firmware loads without an error every time, and then: after the first wake it never
gets past "started" (`a0`, its reference scan does not end, our wait of half a second runs out), and from the second wake on its watchdog says 24 to 48 ms later that it hangs
(`fd`). Loading it again, twice as slowly each time, and its own reset line change nothing, so it is not the touch half that is in the wrong state.

Lenovo's description of the panel in this tablet's device tree (`mdss_dsi_baldur_nt36523_csot_3k_dsc_vid`) starts the glass from its reset at every wake: reset line low 11 ms,
high 1, low 3, high 10; 24 commands; sleep out, 105 ms; display on, 40 ms; the touch firmware after that. Linux's driver sends the same. Some of the commands are about the
picture, others (register pages 0x23, 0x27, 0xe0, 0xf0) are not. `baldur-panel-start=1`, live `debug.baldur_panel_start`, does it here (`PanelStart.h`). The reset line is pin 10
of the power chip number 5 (`BaldurQcom/PmicPin.h`); it is only used after the pin has said that it is an output, enabled and high, as the boot loader leaves it.

`sysctl debug.baldur_touch_state` tells whether the touch controller scans, without a finger: the electrodes' raw values are read twice, 40 ms apart, 0.3 s after each load.
While it scans they are never the same.

## USB in the dark

The USB controller, its PHY and five clocks run from the start on, whether something is plugged in or not; both PHYs are kept from suspending on purpose
(`keepPhysAwake`), and Android switches all of it off. `baldur-usb-rest=1`, live `debug.baldur_usb_rest`: after a dark minute with nothing plugged in the host goes, as it
does before a sleep of macOS, and the controller loses its clocks and its power. It starts again when a display is lit, so a keyboard plugged in while it was dark is found
then, as under a closed lid. With something plugged in it never rests: a USB key can wake the display. The supplies stay on (audio shares one of them). About 4 KB of
Apple's host object stay in memory each time, hence the minute. The second start of the host has **never run on the tablet**; the default is 0 until it has, and until the
watts before and after are measured.

## Why macOS says 12 GB on a 16 GB tablet, and `baldur-more-memory`

macOS manages one run of memory, 12.98 GiB from 0x8c0000000 up, and Activity Monitor rounds that down. Android itself has 15.0 GiB: 2 GiB below 4 GiB of address
space belong to the hypervisor, TrustZone, the modem, the DSPs and the drivers' fixed buffers. Between the two lie 892 MiB that Android uses as ordinary memory:

| addresses | size | |
| --- | --- | --- |
| 0x880000000 to 0x886000000 | 96 MiB | `lcp_dare_region`: the hypervisor lends it to protected owners. Never touched |
| 0x886000000 to 0x8af600000 | 662 MiB | nobody's |
| 0x8af600000 to 0x8b0000000 | 10 MiB | the firmware's and the boot loader's |
| 0x8b0000000 to 0x8b8500000 | 133 MiB | nobody's. The port's author has tested it for 13 minutes (his round 121) |
| 0x8b8500000 to 0x8c0000000 | 123 MiB | the boot loader does not list it as memory |

Boot argument `baldur-more-memory` (kernel patch 0135 and `BaldurMorePages.cpp`, after the author's commit cb4e867; his version left out the first run as a whole):
absent or 0 nothing at all; 1 tests the pages of both runs and gives macOS none; 2 tests, then gives it the 133 MiB; 3 tests, then gives it both, 795 MiB. A run is
taken only if the firmware's own map at that start calls all of it free, and only after a pattern has stayed in every page for 60 s. **3 is the everyday setting since 29 December:** 13.76 GiB; two hours on the tablet, 9,000 MB and twice 10,000 MB
filled and read back without one wrong word. Not seen yet with a real monitor.

Below 4 GiB there are four more runs that Android uses as ordinary memory, 802 MiB together: 0x9d000000 to 0x9fc00000 (44 MiB), 0xa5a00000 to 0xac000000 (102), 0xc2200000 to
0xd7800000 (342) and 0xdfe00000 to 0xf3800000 (314). MiaM1ku's port for the same tablet gives macOS runs like these. The gaps hold the DSPs' memory and our drivers' fixed
buffers (sound 0xac000000, Wi-Fi 0xb0000000, the panel 0xba000000, the monitor 0xbe000000). Word 5 tests the four and gives none, 4 tests, then gives them; the same two
conditions. **The kernel with these words starts (29 December); the words themselves are not yet run.**

## A still picture does not need 120 refreshes

Lit, idle, lowest brightness (28 December 2026): 2.75 W at 120 Hz, 2.24 W at 60. The display driver has slowed the panel to 60 and 30 Hz from the beginning, but only after
two seconds without any picture, and never while a program has macOS's frame clock. In the long runs that was 0 to 5 % of the time: one graph a second, a cursor or a
program with a `CADisplayLink` is enough to hold 120 Hz.

`baldur-idle=2`, or live `debug.baldur_panel_rate` (Y700.app, "Try Out", "Refresh a Still Screen Less Often"), looks at how the pictures come (`PanelRate.h`): three in a
row, each within 60 ms of the one before, or a finger, are motion and get the full rate, for 0.7 s after the last picture and 2 s after the finger. Everything else is shown at
60 Hz, and the rate does not jump up and down with each lone picture. A film has a picture every 42 ms at the slowest, so it keeps the full rate. 30 Hz stays for a
screen on which nothing happens for 30 s and whose frame clock is off: macOS makes up for a refresh that is missing for 25 ms.

macOS is told the chosen rate all the time; only the refreshes it hears of become fewer. Tests: `panel_rate.cpp` (the rule, eight situations, before and after),
`panel_scan.cpp` (the driver with a display controller made up for it). Not yet seen: whether a change of the rate shows on the glass. So 1, the old rule, stays the default.

## Dark by the power key: macOS went on drawing

29 December, image `clock1`, tablet dark by the key, at the charger, quiet:

| state | wake-ups a second | power |
|---|---|---|
| panel dark, macOS knows nothing | 607 (kernel 327, WindowServer 206, Chrome 52) | 610 mW |
| the same, macOS's own display sleep as well | 163 to 181 (WindowServer 0) | 472 to 512 mW |

Tried first and taken out again (529dd61): our display driver's frame clock slowed to 10 a second in the dark. It changed nothing: macOS makes its beat for
programs (`CADisplayLink`) itself and went on at 120 (`tools/frameclock` in the notes' repository). What helps is that macOS knows: `baldur-lid=2`, see
[baldur-platform.md](baldur-platform.md). Now and then macOS's own housekeeping (`StorageManagementService`, `dasd`) takes 0.8 to 1.3 W for some seconds.

## A core that sleeps past its timer

30 December 2026, second start of image `radio2`, 45 s after the start: core 5 went to retention with a timer a second ahead (the log writer's) and did not come
back for 29 s. In that time it took no interrupt at all, although macOS was still starting and surely called it. The writer's watch then ended macOS ("log writer
stalled for 30 s"), and the tablet restarted into Android. It is the only one in 123 logs; in 1,012 reports of the cores' waits before it, no core ever came more than 1.6 ms after
its timer. Not known: whether the ring was lost, was taken and never ended, or the core hung in the firmware. The system's coordination of the cores' states
(`baldur-sleep-deep=1`, PSCI's OS-initiated mode) is in use in about twenty of those runs, this one among them.

So the cores look after each other (`Overslept.h`): four times a second one that has just woken compares the others' timers with the clock. A core more than 100 ms
late is written down with the state of its timer line in the interrupt controller, and called. The log says "core N SLEEPS PAST ITS TIMER" with that state, and "core N woke ... ms after
its timer ... by line L after C calls" once it is back. If a call brings it back, macOS goes on.

31 December 2026: twice more, both times core 5 again, at about 60 s after the start, and it stayed in retention for good: over 1,300 calls in eight minutes brought nothing. The control processor's
own counters (`debug.baldur_depth`) had one single retention for it since the start, the others tens of thousands. Core 4 did it once and answered the third call. All of these starts had PSCI in OS-initiated
mode (`baldur-sleep-deep=1`), which only the chip's deepest state needs. Linux on this tablet lost cores in retention for good too, as long as its ordinary idling could ask for the system's
state (joonhoekim, patch 0106). So the mode changes only around a sleep that goes that deep, while no core is in a state of the firmware's (`baldur_idle_coordinate`, `stillIn` in `Overslept.h`), and back
afterwards. Whether that was the cause, many starts have to show.

The way back is refused: `the firmware does not take the cores' coordination back: -3` after every deep sleep (DENIED). That is the standard: SET_SUSPEND_MODE goes back to the platform's
coordination only when all other cores are off (Trusted Firmware: `psci_set_suspend_mode`), and ours only rest. So the firmware leads from the start until the first deep sleep, and from then
on the system does. If a core is ever lost after a sleep, the seven others have to be switched off (CPU_OFF) before the switch back.
