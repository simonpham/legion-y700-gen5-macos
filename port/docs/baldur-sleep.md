# baldur-sleep: a system sleep that switches nothing off

Status 2026-12-29. **macOS itself sleeps and wakes on this tablet** (level 3, the chip in its deepest state, 130 s at a time, image `sleep18`): its own log says "Entering Sleep
state" and "Wake", Wi-Fi answers within two seconds of the wake, the audio DSP lives. Before that the board alone slept 43 of 43 times, and 8 of 8 with sleeps of up to 93 s.
Off without `baldur-sleep`. The real power key has not ended a sleep yet: it was always the time limit.

The first run ever (24 December, three rehearsals, level 1) was a kernel panic before any core stood still: the loop over the cores ran to `MAX_CPUS`, and `cpu_datap()` asserts that
the core exists (`cpu_common.c:87`, core 8 of 0 to 7). The host test had `MAX_CPUS` equal to the number of cores and could not see it; now it has more and finds the old code.

## Decision

The smallest safe step is Linux's s2idle, without any deeper state: macOS stops its drivers as on every Mac, then **no core is switched off**. Cores 1
to 7 stand still in bound kernel threads with interrupts masked; the boot core looks at the power key and a time limit twenty times a second and pings
Gunyah's watchdog. They wait in WFI, or in the retention state (PSCI `0x4`) that `baldur-cpuidle` already uses on this tablet. Never used: CL5
(`0x01000054`), SS3 (`0x0200c354`), `CPU_OFF`, `SYSTEM_SUSPEND`, any RPMh vote. So nothing has to be restored but the clock.

Before that comes a **rehearsal** (level 1): all cores stand still for some seconds while macOS and its drivers know nothing of it. It proves parking,
wake-up, clock and watchdog without the risky half (drivers going down, USB, lock screen).

What it does not do: CX, memory, display controller and the DSPs stay powered. How much this saves against a dark idle tablet is not known; it may be little.
Gain comes later, when drivers give up their votes. The log compares the chip's own sleep counters before and after.

## Boot arguments

| argument | effect |
|---|---|
| `baldur-sleep=0` or absent | nothing |
| `=1` | rehearsal, only with `-test` or `-dark`. First time WFI, from the second time retention |
| `=2` | macOS may sleep, cores in WFI |
| `=3` | the same, cores in retention |
| `baldur-sleep-max=<s>` | wakes by itself. Default 30 with `-test`, else 120. 0: only by the key; never more than 60 s when the key cannot be read, nor more than 45 s when the sensors of the audio DSP do not come to rest before it or a cover's magnet is watched. Live: `debug.baldur_sleep_most` |
| `debug.baldur_sleep_level` | goes down from `baldur-sleep` and up again while macOS runs; at 3 the daily use proves its alarm clock with four short sleeps of level 1 first |
| `baldur-sleep-test=<s>`, `-count=<n>`, `-gap=<s>` | sleeps by itself, first after s seconds, n times (1), so far apart (60) |
| `baldur-sleep-dark=<s>` | daily use: a tablet closed by its key or a cover sleeps after so long; docs/baldur-idle.md (0: never) |

Level 2 or 3 falls back to 1 while `baldur-usb` is 2 or 3 and `BaldurUsb` is one that does not take its host down.

The kernel's half is `src/UniXNU-baldur/patches/xnu-12377/0130-baldur-s2idle.patch`, the board's `package/BaldurIdle/BaldurSleep.cpp`. `BaldurUsb` takes its
host down before a sleep and starts it anew, `BaldurAudio` switches the amplifiers off, `BaldurDesktop/tune.sh` lets macOS sleep only when the image has
`baldur-sleep=2` or `3`.

Tested on the Mac: the kernel's half with eight threads as cores (200 sleeps, stray IPIs, a core that stays busy; address, undefined behaviour and thread
sanitizers): no wake-up lost, not a tick of the clock lost or invented. That cannot show what the hypervisor, the interrupt controller or real drivers do.

## Our drivers

Judged by reading the code. "Freeze": what happens at level 1, and at 2 and 3 to every driver without sleep handling.

| driver | freeze | macOS sleep (2, 3) |
|---|---|---|
| UFS | survives: commands finish in memory, the interrupt waits | the same; no hibern8, no rail change |
| Wi-Fi | survives; the access point may drop a long sleeper (group key) | no hooks; `onLinkLost` leads to a new join. AWDL knows sleep |
| Bluetooth | survives, chip stays powered; its line is parked when the main supply may go (stage 4) | the same; devices may have to reconnect |
| touch | survives: polled, controller keeps power and firmware | the same |
| display (GOP), backlight | survive: panel controller stays on, backlight off before | the same; never the black panel of Gen 4 with state 3, because nothing loses power |
| GPU | survives | `iceland_gpu_sleep` around it |
| USB | survives | **does not**: Apple's xHCI driver saves and restores the controller, ours comes back dead (seen by MiaM1ku). So the host goes before the sleep |
| audio DSP | survives when silent; no freeze in daily use while sound plays | amplifiers off first |
| sensors, light | on that DSP a watchdog bites about a minute after a request that nobody answers (seen on the Pad 8 Pro). So before every sleep all streams are switched off and nothing may be under way (`baldur_sensors_rest`, 0.8 s at most); then sleeps of 93 and 130 s left it alive | the same |
| battery, charging | survive: the SOCCP charges by itself, limit included | the same |
| haptics, camera, video, SD, DP, thermal, buttons | survive: threads stand still, interrupts wait | the same; DP only logically |

## Tests

Every test is one `tools/lab-run.sh` run; append to the daily `baldur-boot-args`. `baldur-lab` counts macOS's clock, which stands still in a sleep.

**Test 1, silent, nobody there**: `baldur-sleep=1 baldur-sleep-test=90 baldur-sleep-count=3 baldur-sleep-gap=30 baldur-sleep-max=20 baldur-lab=300`

In the log, in this order (`BALDUR Sleep:`):

1. `level 1: power key readable, 1024 interrupt lines` (the number may be smaller, not 0) and `kernel 0 (0 is good)`.
2. Three times `all cores stop now`, then `sleep N over after 20000 ms by the time limit`, about 400 looks, 0 unread, 0 refusals, no `NOT all of them`.
   Also the first with `waiting in WFI`, the others `in retention`.
3. `test over: slept 3 of 3 times`.
4. After each sleep: Wi-Fi still has its address, touch still polls, no `DSP crashed`, no UFS or GPU recovery, no new USB lines. The calendar is right:
   the log's wall clock moved on by 20 s while its uptime did not.

`early` in the thousands means that an interrupt outside the masked lines stays pending (`last line` names it): harmless, but the boot core does not rest.

| next | arguments | question |
|---|---|---|
| 2, 3, 5 | done 29 December, by the daily use's way (`tools/live/dailysleep.sh` of the notes) with the everyday USB, levels 2 and 3 | macOS goes down and comes back |
| 2 | `baldur-sleep=2 baldur-usb=0 baldur-sleep-test=120 baldur-sleep-max=30 baldur-lab=420` | does macOS go down and come back; Wi-Fi, touch, sound afterwards |
| 3 | the same with the daily `baldur-usb=2` | does the USB host start a second time (never run) |
| 4 | the same as 3, somebody presses the power key before the limit | wake by key, panel lit, lock screen |
| 5 | `baldur-sleep=3` | the same in retention |
| 6 | done 29 December: level 1, 90 s | the sensor DSP survives longer than a minute, with its sensors at rest |
| 7 | `baldur-sleep-dark=300` for a night, battery level before and after, against a night without | is it worth it |

## The chip's deepest state (`baldur-sleep-deep=1`, not run yet)

A step towards a sleep in which the chip's main supply (CX) goes off and the memory refreshes itself. PSCI is told once, at the start, that the system
coordinates (`SET_SUSPEND_MODE` 1). In a sleep every core asks for retention (`0x4`), the last of the two big ones for its cluster (`0x01000054`), and the
boot core, once all others are on their way, for the chip (`0x0200c354`). All of them come back like a function: nothing has to be restored. A refusal
means retention or WFI for that round. `Descent` in `IdlePolicy.h` has the rules; its test runs eight threads against a firmware that refuses as the
specification says.

Only in a system sleep. While macOS runs, these states stay forbidden: Linux on this tablet reset twice in 78 minutes of ordinary idling with them, and
never in its s2idle, which uses them too (joonhoekim). PiPiGaui's port on this model asked for the chip's state 56 times, by the clock, and came back
56 times (R175s); there the other cores had been switched off.

**It works on this tablet model** (PiPiGaui/UniXNU-baldur, records R177 to R177p of 28 December 2026, `devices/baldur/records/`): the same `0x0200c354`, the same
way of asking (the system coordinates), 12 and 60 s at a time, 24 to 120 entries each, no error and no early return; the core's own timer woke it every time, all
eight cores, the panel and SSH came back. The processors' own counter agrees with the calls, 99 % of the time in the state. The counters for CX and the memory stood
still there too. Different there: the other cores are switched off (`CPU_OFF`), here they rest. Wi-Fi came back by itself but often lost its connection first (reason 6).

Test, with somebody beside the tablet: `baldur-sleep=1 baldur-sleep-deep=1 baldur-sleep-line=1 baldur-sleep-test=90 baldur-sleep-count=6 baldur-sleep-gap=30
baldur-sleep-max=20`. Sleep 1 is WFI, 2 retention, 3 and 4 the same with the wake line, 5 and 6 the deepest state. **The deepest state always has two alarms**, the core's
timer and the power chips' clock, and it is only entered when that clock has just ended two lighter sleeps without a fault (`IdlePolicy.h`, `testSleep`). The log then says `the chip's deepest state: granted N times`. The counters of `ram@c3f0000` are
expected to stand still: our drivers' requests to the power controller hold for the sleeping chip as well, because they are only ever sent for the
running one.

**The wake comes before the requests are taken back.** Once CX is down, a core's timer no longer reaches it: the twenty looks a second, the pings and the time
limit all stop, and Gunyah's watchdog ends it after 30 s (yzddmr6 lost a tablet's sleep that way, 2026-12-10). Only what is wired to the wake controller (PDC,
`0x0b220000`) brings the chip back. On this tablet the power chips' interrupt is its line 1 (interrupt 778): the power key, the charger and the alarm of the power
chips' clock, which then also has to stand in for the time limit and for the pings. That is `baldur-sleep-line=1`, below. Taking the requests back is the step after it.

Until then the deepest state is only asked for while a request of ours, acknowledged, keeps CX on (`SleepRequests.h`; usually `SN4`, the Wi-Fi chip's way to the
memory, and `SN2`, USB's). Without one the cores only rest in retention, and the log says so.

### The wake line (`baldur-sleep-line=1`)

`WakeLine.h` sets the power key's interrupt and the clock's alarm (`rtc@6100`, block `0x62`) to ring, opens line 1 of the wake controller for them and puts all
of it back afterwards, an alarm of Android's included. In a sleep the boot core then takes interrupt 778 and nothing else: the alarm comes every 8 s for the
watchdog and the time limit, the key at once, and the core's own timer stays as a reserve every 10 s. The log says how often that was needed (0 is good).
Somebody else's interrupt on the same line cannot be answered here: after three of those the line is closed and the key is looked at 20 times a second again.
MiaM1ku's port wakes the same tablet over the same line (`baldur-sm8850-s2idle.patch`); the registers were read there and in Linux, the code is new.

**First run on the tablet (kernel 137, 29 December 2026, log 101): six sleeps of 20 s, six wakes, no error; touch, sound, Wi-Fi, Bluetooth and films worked afterwards.** But the
core that watches never rested: 7 to 9 million waits a second, all ended by line 27, the core's own timer. An interrupt that the hypervisor has handed to a core stays
pending until the core acknowledges it, whatever the source does since, and nobody acknowledged this one. The wake line stayed up for the same reason after its first
alarm, was taken for somebody else's and switched off, so the deepest state was never asked for. Since then `baldur_take()` takes the timer and the board's line, and
the log also counts how often the other cores came out of their wait. `tests/sleep_wait.py` runs that part of the patch against such a controller.

**Second run (kernel 152, log 103): six of six again, the last two in the chip's deepest state (`0x0200c354`), granted 12 times, 0 refusals, back in 1.7 ms.** The watching
core came out of its wait 5 to 12 times in 20 s, the others never (in plain WFI 416 times), and the wake line's alarm ended every wait. The counters of the always-on
block, CX and the memory did not move: our drivers' requests keep the main supply on.

**It can be tried while macOS runs, without any sleep:** `sysctl debug.baldur_wake_line=5` lets the alarm ring in 5 s and once more 3 s later;
Tried on the tablet on 29 December 2026, three times out of three: 5 s asked for, awake after 5.7 s; 12 and 12.7; 3 and 3.7. `sysctl debug.baldur_wake_told` says how it went, for instance `alarm after 4310 ms (5 s asked for); alarm after 2990 ms (3 s asked for); all put back`.
A press of the power key meanwhile is told too. The first try on the tablet (29 December) set nothing: the clock's block belongs to another
processor. It is only read, and every processor may read every block. In a test at level 1 the line is used from the third sleep on.

Before the first sleep of a test the log lists what stands (`requests: …`): ours by name and value; what the boot program sent in our name and left in the request
slots; and the buses that neither names. A bus of the third kind must not be switched off blindly: nobody could put it back. `QcomRpmh.c` remembers ours, all
drivers but the video core go through it; the video core's three are in the words it shares and are printed too.

## If it does not wake

1. The time limit wakes it: the boot core compares the raw counter itself, no interrupt of a device and no thread needed.
2. A core that does not park within 1 s, or does not answer within 0.1 s: no sleep, all go on, the log says which core.
3. The waiting itself hangs: nobody pings Gunyah's watchdog, the tablet resets after about 30 s and starts Android (macOS only ever starts by `fastboot boot`).
   `lab-run.sh` then fetches the log; its last line is `all cores stop now`, because the log is flushed right before.
4. A driver hangs on the way down or up (levels 2, 3): XNU's own watchdog panics after 180 s, which restarts the tablet (at once with `baldur-lab`, else after a minute).
5. By hand: the power key held for a long time (the PMIC's own reset).

Limit of point 3: it relies on the watchdog being armed (`uefi-watchdog=1`, as in every image). A hang in which the boot core still loops and pings is
ended only by the time limit, so tests always have one.

## Risks

- Clocks. `mach_absolute_time` stands still, so drivers' timeouts do not expire. The raw counter runs on; only `BootReset`, `BootLog` and `BaldurIdle` read it,
  all harmlessly. `mach_continuous_time` counts the sleep, also at level 1: Wi-Fi uses it for ages only (scan results, link up since; its timers run on
  the clock that stops), the DP display for time stamps. In user space, timers on the continuous clock fire after the sleep, as on every Mac.
- Interrupt lines are switched off at the distributor and on again. A line that a driver switches on in between is caught by the second round.
- Levels 2, 3: macOS locks the screen, and there is no keyboard. The user would have to turn that off (`sysadminctl -screenLock off`, needs the
  password) or use a USB or Bluetooth keyboard.
- Every wake-up of macOS is a full one, also by the time limit; the panel stays dark then, but applications run.
- With `baldur-sensors=2` and the limit of 45 s, a night consists of short sleeps. Level 1 suits that better than taking all drivers down each time.

## Unknown

- Power saved; whether `ram@c3f0000`'s counters move at all.
- Whether all eight cores in retention at once is treated by the firmware as something deeper. Each asks only for `0x4`, a core state; MiaM1ku reports eight cores
  in it on this tablet. That is why the first rehearsal uses WFI.
- The true time of the sensor DSP's watchdog here, and whether its stream continues after a pause.
- Wi-Fi after minutes; how Bluetooth devices take it.
- The second start of the USB host; what a disk that was mounted on it does (it is pulled out).
- What macOS's daemons and applications make of a sleep on this board.

## Origin and licences

Everything here is written anew; no code was copied. BSD-2-Clause-Patent, except `0130-baldur-s2idle.patch`: APSL-2.0, like the XNU files it changes.

| source | licence | taken |
|---|---|---|
| yzddmr6/onepluspad-2pro-macos, k27 patch 0062 (from lenzhang's and leozhang's UniXNU-xiaomipad8pro) | repository BSD-2-Clause-Patent, XNU patches APSL-2.0 | the method: bound threads, polling boot core, clock set back |
| MiaM1ku/Y700-5th-Gen-macOS (the same tablet) | s2idle patch APSL-2.0, `BaldurHostSleep.h` BSD-2-Clause-Patent | facts: eight cores in retention work, the xHCI must go first, lock screen trouble |
| chenyuhao0628/legion-y700-gen4-macos 3cca6ef, f467c14 (SM8750P) | BSD-2-Clause-Patent | facts: state 3 lost the panel, state 2 worked with a new Wi-Fi join; tests limited to 30 s |
| Nothing1024/y700-gen3-macos 49a592c | BSD-2-Clause-Patent | nothing: its "s2idle" is a counter in a screen-off state machine, no core is parked |
| joonhoekim/tb323fu-linux | GPL-2.0 | facts only: s2idle works on this tablet, cluster states at run time reset it |
| Linux s2idle | GPL-2.0 | the idea only |

### Giving the requests back for the time asleep (`baldur-sleep-lists=1`, `=2`)

The power controller has two lists of its own per sender: slots 3 and 4 of drv-2 for the sleeping state, 5 and 6 for the waking one (`qcom,tcs-config`). It sends the
first when the last core has gone and the second before a core is back, so nothing of ours has to run while a supply is away. Linux (`rpmh_flush`) and yzddmr6's port
do it this way. The boot program leaves all four empty here.

| stage | what the lists carry | what it can break |
|---|---|---|
| 1 (`=1`; first run 29 December, log 105: the lists stayed empty, see below) | the buses our drivers asked for and the controller acknowledged (SN4, LP0), the same value in both | nothing changes. The status of each command (`+0x40`, bit 8 sent, bit 16 answered) shows whether the lists are used at all |
| 2a (`=2`, written, not run) | after a sleep in which both lists were sent and answered in full: LP0, the sound block's bus, at 0 while asleep | sound after the sleep |
| 2 | the multimedia, sound and boot program's bus requests at 0 while asleep; SN4 stays and holds CX | whoever works through them during a sleep |
| 3 | every bus at 0, `xo.lvl` too: CX may go | UFS, PCIe with Wi-Fi, USB, the serial engines and the SMMU lose state. Each driver has to be able to stop and start again first |

Linux marks CN0, MC0, QUP0 to QUP4, SH0 and SN0 as "keepalive" on this chip: at 0 **only** in the sleeping list, never while a core runs. MMCX and MXC stay on for the
display controller's registers, as in yzddmr6's port. That port reports CX off for 98 to 99 % of a sleep, on the Pad 2 Pro (SM8750); for this tablet nobody has shown it yet.

`SleepLists.h` fills the lists on the last core with all others stopped, and empties them on waking. It leaves them empty when a driver was stopped with a request under
way, when somebody else's words are in them, or when they do not read back; the taking list is never on without the giving one. The test uses them from the second deep sleep
on. Host test: `BaldurIdle/sleep_lists`.

**First run (`sleep14`, kernel 153, log 105): seven sleeps of seven, the deepest state granted 18 times, but both lists stayed empty.** The code took the controller only
for version 3, and this chip has a newer one with the same registers: Linux uses that layout for "3 or later". Now the layout alone decides (`qcom_rsc_layout`, which has the
status register too), the host test runs versions 2.7 to 5, and the log names the version.

**Second run (`sleep15`, kernel 154, log 107): eight sleeps of eight, the deepest state granted 16 times, both lists filled (three requests each), and the controller sent neither.**
Not one command had the mark "issued", so nothing was taken away and the sound block's bus stayed on. The controller is version 4.3 with 8 slots of 16 commands. Linux writes the
next wake-up time into the controller only where it has a slot for that (`CONTROL_TCS`); this tablet's device tree gives it none, so that is not what is missing.

**Asking the controller does not help either.** Linux's `rpmh_read` was tried on 30 December (00:29, image `ask1`): all 47 questions were answered without an error, and
every supply and bus "stood at 0", `xo.lvl` and `lcx.lvl` too, which we hold at 3 and 7. Linux uses it for voltages only. Taken out again.

**So a witness decides that can be measured:** the memory's clock, which has a register of its own (0x310ba050). The base request asks for 547 MHz; the waking list
asks for the boot program's old 3187. When the first core is back, and all others still stand, the clock is read: at 3000 or more the controller has sent the list,
because nobody else could have asked. Afterwards the memory's driver sends its own requests again. Only once that is proven does the sleeping list take anything away.

| `baldur-sleep-lists`, live `debug.baldur_sleep_lists` | what is gone while all cores stand still |
|---|---|
| 0 | nothing, there are no lists |
| 1 | nothing, only the witness |
| 2 | the sound block's bus (`LP0`) |
| 3 | the display's, video's and cameras' way to the memory (`MM0`) and the way to everybody's settings (`CN0`) too: the boot program's requests, given back as it left them |
| 4 (written 30 December, not run) | the memory itself and the way there (`MC0 SH0 SN0`), the serial engines' way (`QUP1`), and `xo.lvl`: nothing of ours holds the main supply. Only while the storage and the graphics block rest, the radio is off, Bluetooth's serial line rests and the system cache keeps its slice 12; else the sleep stays at 3 and the log says why |

**The memory rests too.** Until 30 December it kept the clock of the last moment awake for the whole sleep, up to 2092 MHz. Now its driver takes its own request back
first (`baldur_memory_rest`), and the log says at what clock the memory ran when the cores went.

### What it takes to switch the main supply off

Read on 29 and 30 December 2026 in yzddmr6/onepluspad-2pro-macos (SM8750), where the main supply is off for 98 to 99 % of a sleep. In this order, one at a time:

| step | why | here |
|---|---|---|
| an alarm over the wake controller | a core's own timer does not reach the chip any more; their tablet was reset by its watchdog | done, the wake line |
| the lists are really sent | else nothing changes | the witness above |
| the system cache's slice 12 (ISLAND1) reserved, before the audio DSP starts | without it the chip resets | `BaldurLlcc.h` has the way, not yet this slice |
| the charger's processor (SOCCP) parked (here it sleeps by itself: 48 times in the first minute, by its own count, 30 December) | the boot program leaves it running without a bus request of its own. With all buses at 0 it, and the tablet, did not come back. Until it is parked, `SN3 SN0 SH1 SH0 MC0 ACV` keep a small request asleep | Android tells it "sleep" and "wake up" by bits 9 and 10 of its smp2p word (`remoteproc-soccp`, "wake-ack" answers); we send neither. Here it sleeps by itself 99 % of the time and comes back every two seconds or so for some 20 ms, by its own count. Stage 4 waits up to 100 ms until it sleeps; if it does not, the sleep stays at stage 3 |
| the storage at rest | its controller, its link and its address unit lose what they know with the main supply | `baldur-sleep-storage=1`: the last core sends the link into Hibern8 and stops the nine clocks; `=2`: the two power domains go too, with their registers kept. On the way back everything is compared before the first command; if a register is lost, the machine stops instead of writing. Stage 4 asks for `=2`: only then the memories inside keep their words. A link that does not answer before anybody has moved it gets its timer back, and the sleep goes on without this rest. Written and tested against a model on 30 December, not run |
| the graphics block at rest | its clock controller, its address unit and its clock hang on the main supply; without its settings the block would read and write memory untranslated | its controller goes into the slumber of `baldur-gpupower=4` before the cores stop; the last core notes the address unit and brings it back before anybody can draw (`GpuKept.h`). If that fails, the machine stops. The order is yzddmr6's. Written on 30 December, not run; a review found that the way back would have stopped the machine every time (one step was not told that the clock controller had been read), and the test now runs the real steps (`ig_back_on`) |
| Bluetooth's serial line at rest | the engine loses its clock, and a byte the chip sends then is gone: the stream has lost its place and Bluetooth is dead until the next start | `uartRest` / `uartBack` (`BtBringup.h`), asked for by a thread before and after (`baldur_bluetooth_rest`): the chip is told to wait by a plain output that needs no engine, what it had begun is taken in, the clock votes go. Afterwards the engine gets all its settings again, whether it lost them or not; the log says how many. The controller stays on with its connections. If the line cannot rest the sleep stays at stage 3. On this Mac: 877 such sleeps under a talking client, the engine empty after each, no byte lost. Not run on the tablet |
| touch, amplifiers, motor, backlight | their engines hang on the same supply | idle in a sleep. Linux writes their settings once at the start, so they should keep them; the lab compares (`SleepKept.h`). The clock votes, on which their engines run, are compared after every sleep of stage 4 and given again if they are gone, before another core runs |
| `mmcx.lvl` stays | the display controller forgets everything without it: a black panel after the first sleep | nothing to do |
| `xo.lvl` 0 asleep, 3 in the waking list | else the clock has no request of ours after the first sleep | |
| the boot program's own requests 0 asleep, its value again in the waking list | the controller keeps them for ever: here `SN0 MM0 CN0 CN1 CE0 IP0 QUP0 QUP1 QUP4 CO0 QPC0 ACV` | `requests` in the log names them |
| The radio at rest (`baldur-wifi-sleep=1`) | told that the tablet sleeps, still joined, its link's protocol in M3 | the firmware refuses while it is joined (30 December); off |
| Wi-Fi's way to the memory (`SN4`) 0 asleep | the biggest user | its link has to be down first: `baldur-wifi-sleep=2` takes the whole radio off. First run (30 December, `radio1`): the sleep was fine, the way back stopped the machine; the last line that reached the storage is the one before the first read over the new link, but only such steps are written out at once, so it may have come further. Two mistakes found in the way down: the order to rest (`PME turn-off`) stayed in the port, and no 100 ms for the link. `radio2`, with both corrected: the link came back and the radio answered, then the machine stopped as soon as the firmware's start was asked for. `radio3`, the power domains, the way to the memory, its clocks left on: the same, so none of those. (The chip's own switch was to stay on as well, but the way back pulled it down for 10 ms in any case; since then `4` really leaves it alone.) Two things a reset takes away were given once and never again, and **neither correction has run on the tablet yet** (`radio6` has both). (1) The chip's configuration space, and with it the address its messages go to: the radio core writes that when it is probed, and afterwards only switches the messages on. Linux saves and restores that space around a sleep (`pci_restore_state`); so does `EndpointState.h` now. (2) The pause and the context registers that the chip's loader needs before it is offered the firmware: they were given before the first image only (`core/0026`). In the logs the way back ends at "Power on setup success". The next line, "contexts programmed before the image", was printed once per start only, so its absence says nothing; the one after it would come some 22 ms later. In that window lie both the chip's first message, to address 0, and its first read of the image from the memory. The first is the stronger suspect: such a write goes nowhere and holds up the answers to the processor behind it. A review found no other difference that could stop the machine. The way back now writes down where the messages went and go, looks whether the SMMU still knows the radio's streams, does not go on without the way to the memory, and looks for messages itself until the first interrupt has come. The way down lets the port agree to L1, as Linux does: until now the link never reached L2. The power domains stay on as in Linux (`PWRSTS_RET_ON` on most sister chips) and rest by themselves when CX does. `debug.baldur_wifi_keep` leaves the way to the memory (1), its clocks (2) or the chip (4) on for a test. `debug.baldur_sleep_radio=1` and `0` (with `baldur-sleep-lab=1`) take the radio down and back without a sleep |
| the other processors asleep | each keeps the supply on by itself | done: in a sleep the sound processor and the charger's both sleep (30 December, `debug.baldur_depth`); only our own requests hold the supply |

### If a sleep does not end (`LastWords.h`)

With all cores but one stopped and the storage at rest nobody can write a log. So the sleep writes its steps into Android's crash record in the memory (`0xc2040000`, the
console part), which a warm restart leaves alone. The next start of macOS says "THE LAST SLEEP DID NOT END. It came so far:" and Android shows the same in
`/sys/fs/pstore/console-ramoops-0`. The radio's way back writes there too, line by line. Everybody back: the record is emptied.

### Did the block really sleep? (`baldur-depth=1`, `debug.baldur_depth`)

"Granted" is the hypervisor's word: it took the wish. The chip counts for itself, in two places, and both can be read without touching anything:

- **the shared memory's item 631** ("apss" of Linux's `qcom_stats.c`): how often the whole block slept and for how long;
- **the control processor's table** (`qcom,cpuss-telemetry`): 62 counters with names, `c4ent_20` to `c4tnr_27` for the cores, `cl5ent_1N` for the clusters, `ss3ent_0` for the
  block; `ent` is how often, `tnr` how many milliseconds. One SCMI message (protocol 0x80, GET_PARAM) tells its address.

**Android on this tablet, dark, cable in, half a minute after its start** (`tools/live/android-sleep-run.sh` of the notes, 29 December): in 25 s the block slept 236 times and 2.8 s,
the small cores' cluster 287 times, the large ones' 72 times. Both places agree. The counters of the always-on block, CX and the memory stayed at 0 there too. So the block can
sleep with CX on and USB in use, and nothing has to be given back first. The next sleep says which level we reach: a core, a cluster or the block.
