# Display turn by the GPU, GPU sleep, GPU recovery, even pictures

Additions to `package/BaldurGopDisplay` and `package/adreno840`. All are off unless a boot argument says otherwise.

## Turning the picture

macOS draws in landscape, the panel is portrait, so every picture is turned by 90 degrees before it is shown. The processors do that by default
(1.4 to 1.6 ms a picture). The display controller of this chip cannot rotate.

| argument | meaning |
|---|---|
| `baldur-turn-diff=1` | write only the 16 x 16 tiles that changed. It still has to read the whole picture |
| `baldur-gpu-turn=1` | the GPU turns the picture and the display's thread waits for it |
| `baldur-gpu-turn=2` | the GPU does it right behind WindowServer's own work |
| `baldur-gpu-turn=5`, `6` | as 1 and 2, and also looks into the processors' caches; only if stale pixels show |

Measured (tests 36, 39, 40): the GPU needs 1.2 ms a picture, done 1.3 to 3 ms after it was given to it. But it stands in line behind the programs' own
work, so more pictures miss their refresh than with the processors (8 % instead of 5 %). The processors stayed the default until round 79
(2026-12-24, docs/performance.md): with a Safari-sized window moving, the processors' turn runs inside the swap call on WindowServer's own
thread (26 % of that thread's time), while `baldur-gpu-turn=2` takes it off the thread, shortens every picture's way to the panel by about 1 ms
(3.9 against 4.1 to 4.5 ms on average), leaves fewer pictures late (10.9 % against 11.6 to 19.5 %) and saves 30 % of a processor while
anything moves (kernel_task 37 % to 8 %). From day104 the everyday image carries `baldur-gpu-turn=2`.

Log: two `BALDUR Turn:` lines every 10 s at first, then every 5 minutes; `BALDUR GpuTurn: ...` for the GPU. A late or lost picture is
drawn by the processors and the GPU gets the next one; the third within a minute, or a wrong one, leaves the turning to the processors for the rest of
that start. A hang of some other program's restarts the GPU, and the driver then gives the picture to it again under the same fence, so it is waited for.
Before 2026-12-27 any restart counted as "lost for good": in m3-log14 a page in Chrome hung the GPU at 1074 s, and the processors turned all 9,189
pictures of the next 100 s (4.3 ms each), at 11 to 13 W. Tests: `BaldurGopDisplay/panel_turn_ways`, `adreno840/gpu_turn_driver`.

## Compressed screen pictures

Off. `sysctl debug.baldur_dp_fbc=1` for the monitor, at once (it blinks for a second or two, because macOS asks a monitor only when it is plugged in);
`debug.baldur_panel_fbc=1` for the panel, from the next login on; no `sudo` for the user at the screen. `baldur-fbc=1` panel, `2` monitor, `3` both from the start.

WindowServer drew every picture of the screen into plain memory. Compressed ones (the Adreno's UBWC) take less than half of the memory traffic: 3840x2160 with
our driver 0.44 ms instead of 0.85 for the whole screen, 0.43 instead of 0.75 to read it (27 December 2026). Three things kept macOS from it:

- the displays said `IOMFBCompressionSupport = 0`. That is the switch now.
- "a virtual machine" (`kern.hv_vmm_present`) rules compression out for any display. `text_fixups` takes that one branch out of
  `AppleDisplay::compressed_pixel_format`; the display's answer alone decides.
- nobody had said what is in such a surface. `package/adreno840/PackedPicture.h` does, for the Metal driver (patch `0044`) and the kernel alike: the
  Adreno's flags and tiles in a `&BGA` surface if they fit, plain rows otherwise and in every `&RhA` one.

The processors cannot read the tiles. The GPU's 2D engine turns or copies such a picture in every mode of `baldur-gpu-turn` and `baldur_dp_gpu`; for scaled
ones, and any that fails, it unpacks it into memory of its own and the processors go on from there. If that fails too the last picture stays and the swap
ends. Three hangs of its own within a minute cost it its address space; it takes a new one after ten seconds. Log: `first compressed picture given to the GPU`,
`BALDUR Turn: a compressed picture ..`, `BALDUR Dp: display: .. compressed ..`. Tests: `adreno840/packed_picture`, `gpu_turn_packets`, `gpu_turn_driver`,
`BaldurGopDisplay/panel_turn_ways` (packed), `BaldurDp/copy`.

## Which pictures are compressed, and which can be read in another format

The Metal driver compresses the pictures programs draw into, whoever may look at them: private, shared and (since 30 December 2026, Metal patch 0078) managed ones. OpenGL makes
every texture managed, so an OpenGL game wrote and read all of its pictures in full before: SuperTuxKart in 2560x1440 went from 58.5 to 87.5 frames a second at the same clock.

The tiles depend on the format. A program may look at a picture through a view in another format of the same size, and got wrong pixels: 87 of 192 cases in
`tools/storagetest` (in the notes), none on an M1 Pro. The Adreno can do it if everybody who writes or reads the picture says so (`MUTABLEEN`, with the format's own order of the
colours). A texture made for such views is marked once in its record (`NM_VIS_ANY_FORMAT_VIEWS`), and drawing, loading and storing tiles, clearing, copying and sampling take it from
there. Three things to know:

- Several samples that end in a marked picture are averaged by the 2D engine. The fast way of the chip writes the colour of one sample there; measured, and in no document.
- Two-byte colours (RG8) have tiles of another shape. They stay in plain rows if such views are wanted.
- Surfaces shared with macOS are never marked, because the display and the video engine read them too. A view of a *compressed surface* in another format is still wrong.

Off, to compare: `NATIVE_METAL_DISABLE_MANAGED_UBWC=1` (boot word `nm-managed-ubwc=0`) and `NATIVE_METAL_DISABLE_ANY_FORMAT_VIEWS=1`.

## GPU sleep

`baldur-gpupower=1` only measures (`BALDUR GpuPower: <s>s busy=...% gaps=...`), 2 lets the GPU core lose its power between pictures while the panel is
dark, 3 also while it is lit, 4 also stops its controller on a dark panel. Levels 2 to 4 need `baldur-gpuidle=1` for the panel's state.

Level 3 in tests 45 and 46: the GPU lost its power whenever nothing moved for 0.2 s, was back after 0.2 ms each time (0.24 ms at most), and no picture came
later for it. In test 41 it had slept only once per start: the driver took the last picture for unfinished work for ever. On 28 December, on battery with the screen dark, level 2 brought the tablet from 2,076 to 1,809 mW (with `baldur-gpuidle=1`,
the cores resting, the flash link still awake). Level 2 is the everyday setting. MiaM1ku's port has the same as `gpu-ifpc=1`, lit and dark.

## What the chip's maker protects it with (`baldur-gpu-guard`, `baldur-gpu-limits`)

Android's driver (KGSL) and, since November 2026, Linux (1c3ce33b3d) tell the GPU's controller about three protections. macOS had none of them. `baldur-gpu-guard` is the sum of:

| part | what it does |
|---|---|
| 1 | the current limits of both supplies (CLX with IFF and PCLX). The secure world has to allow it first, then the controller gets the numbers |
| 2 | the battery's current limit (BCL), the same way, with counters of what it throttled |
| 4 | the clock follows a dip of the voltage (ACD), with this tablet's own value for each speed from its device tree. The always-on processor is told before the GPU gets its power, and told again if the controller refuses |

What the secure world or the controller refuses is left out, the rest stays. Log: `BALDUR GpuGuard: asked 7, on N`. The always-on processor has one mailbox, and the sound's driver uses it
as well: `package/BaldurQcom/QcomAop.c` lets one speak at a time (`BaldurQcom/aop`: 800 lines of two drivers at once).

`baldur-gpu-limits=1` gives every access to one of the GPU's registers an end after 1.7 ms. Without it a lost access waits for the bus, and that ends in the state only a long press of the power
key leaves. `tools/gpu-values.py` compares our start-up values with the maker's list.

`sysctl debug.baldur_gpu_clock` tells the clock, what the heat allows, the memory's level, the protections and the temperatures, and two totals whose differences give the average clock between two
readings. **Watts at two different clocks are not to be compared:** from 40.5 C in the battery on our own rule (`GpuClock.h`, `allowed()`) holds the clock at 902 MHz instead of 1200, and the
same work then takes a third less and draws a fifth fewer pictures.

**On since 29 December 2026** (`baldur-gpu-guard=7 baldur-gpu-limits=1`). The secure world and the controller took all three (`protections 7`). 38 minutes with a WebGL page at
the highest clock, films' sounds and an idle desktop: no hang, no late picture (m3-log73). They protect, they hardly save: the same WebGL page from the same temperature, 4 minutes on
battery each, 1200 MHz: 10.44 W without them, 10.23 with (one run each, 60.3 and 56.8 pictures a second in the last 600). A first run with them looked like 7.1 W; there the tablet
had started warm and our own rule held 902 MHz.

## Even pictures

`baldur-pace=1` gives root `/dev/baldurpace`, the time at which each picture is handed to the panel. `sudo launchctl asuser 501
/private/var/ngpu/bin/baldur-smooth --user 501` opens a window, taps ten times on and beside its round buttons and prints how evenly the pictures came;
`--watch 60` measures whatever moves in the next minute. Times only, no pictures.

| test | what differs | animation of the round buttons, first tap left out |
|---|---|---|
| 43 | light sensor without the filter | 96 pictures a second, 56 % later than 1/120 s, first one after 405 ms |
| 42 | light sensor with the filter (`baldur-light-calm`, see baldur-light.md) | 165 a second, 0.6 % later, first one after 19 ms |
| 46 | macOS has no light sensor | 164 a second, 1.0 % later, first one after 16 ms |

With `baldur-gpu-calls=1` the graphics driver keeps the time of every call programs make (`package/adreno840/GpuCalls.h`), and `baldur-smooth --full` prints
which of them fell into the longest gap, and whose. For images made to measure: the record takes 8 MB, and any program may read those times.

So it was the fades of the brightness that made small animations stutter. Two more things were tried and changed nothing we can measure, so they are off:
`baldur-turn-async=1` (a thread of its own turns the pictures; `2` alternates every 512 pictures for a comparison) and `iceland-gpu-burst-busy=<percent>`
(pictures in a row raise the GPU's clock only when it is that busy). `patches/nm213/0003-windowserver-texture-pool.patch` keeps WindowServer's blur textures for
30 s instead of 1.5 s, so a second tap finds them; it is on.

**A second refresh for heavy pictures** is on. WindowServer has one refresh, 6 ms at 165 Hz, from the start of the drawing to the panel. With Core Animation's own
option CA_FORCE_TRIPLE_BUFFERED_LATENCY it has two. UniXNU's Metal plug-in switches it on for every tablet since 5a3b1bf;
`patches/nm213/0006-windowserver-triple-buffering.patch` makes it a switch for a running system: `notifyutil -s org.baldur.triple 2 -p org.baldur.triple` for off,
1 for on. Log 55 measured both ways: pictures of a small button animation that came later than 1/120 s went from 5.1 % to 0.1 %, and the first picture after a tap
came no later than before. For the change to full screen the two runs are not comparable (macOS drew different animations), so there is no result.

**The change to full screen still loses pictures.** In log 55 it has gaps of 40 to 130 ms. WindowServer's main thread is not the reason: it waits for messages in two
thirds of the samples. In one change the graphics calls that free memory take 110 to 130 ms together, allocations about 55 ms (some 570 MB) and mappings 30 ms.
Freeing later and keeping textures for the next picture are the next things to try.

## Slow pages in System Settings

Opening Displays kept that page's main thread waiting 0.8 to 2 s for one thing, a small picture of the wallpaper (logs lab49 to lab52). The default wallpaper of
macOS 27 is HEVC 4:4:4 in 40 tiles of 512 x 512. Qualcomm's decoder has no 4:4:4, so Apple's software decoder does it, about 33 ms a tile, with one GPU step for
each. An M3 needs about 2.4 ms a tile on its processors. Looking up shaders in the cache is not the cause (0.03 to 0.3 ms each on a Mac), nor are the GPU's commits
(0.07 ms on average on the tablet).

`/private/var/ngpu/bin/baldur-steps --picture FILE` and `--gpu` time the steps one by one: the picture as the page makes it, an empty GPU command after pauses of
0 to 250 ms, a copy into a shared picture and reading it back, and a Core Image step with and without a new context. The lab images run it (steps.txt, and
steps-samples.txt.gz with what the threads were doing). Log 55: a small picture of the default wallpaper takes 1.18 s (2.09 s the first time), one of Sonoma Horizon
1.16 s, both in the software decoder; a Core Image step takes 1.6 ms, 17 ms with a new context. So the decoder is the whole delay. A wallpaper that the
video decoder can read (4:2:0) avoids it.

## WindowServer waits for the display

WindowServer looks for displays once, 0.1 s after its start. When the display driver was not registered by then, macOS drew on a virtual display and the
panel kept the kernel's text (test 44; the two were never more than half a second apart). XNU patch 0126 holds WindowServer's start until the driver is
there, ten seconds at most. Log: `baldur: WindowServer waited ... ms for the display`.

## No notch

The profile's Mac17,11 has a camera notch and an OLED panel, so macOS drew a black pill into the middle of the menu bar and shrank an upright desktop to
leave room for it. `partially-occluded-display = 0`, `oled-display = 0` and `supports-burnin-mitigation = 0` in board.toml did **not** change that (seen by
hand on 2026-12-23). The other two places are `artwork-device-subtype` (1986 in the profile, the height of a phone's screen with a notch or island; now 0)
and `has-round-cornered-mac-display` (now 0). macOS keeps no copy of these answers ("No persisted cache on this platform" in its log). Checked by eye on 2026-12-23: the pill is gone from the menu bar.

## Recovery after a hang

`baldur-gpurecover=1` writes the registers to the log, 2 restarts the GPU, 3 also its controller. The program that hung it gets an error for that one
piece of work, everything else goes on (`patches/nm213/0002-lost-fence.patch` in the Metal plug-in). `baldur-gpuhang=<s>` makes one hang on purpose:
`BALDUR GpuRecover: restart done ...`, then `hang test verdict: ... PASS`.

Test 40 with level 2: the hang was noticed after 1.4 s and the GPU ran again 22 ms after that. WindowServer, the programs and the video decoder went on.

### What counts as a hang

`baldur-gpuhang-mode=3` on the boot line, the everyday setting since 2027-01-01 (2 before); `sysctl -w debug.baldur_gpu_hang_rule=0` or `=2` goes back in a running system. **Rule 3 on the tablet, 1 January:** computations of 5 and 9 s, 6 s of nothing but copies, 6 s of nothing but clears and the 16 scenes of `tools/passbench` finish, their counters moving in every look; a known hang (a pass without the picture its pipeline draws into) is over after 2.0 s instead of 10. Code:
`package/adreno840/BaldurGpuHang.h`, taken over from the port author's 074ea44 (the idea is counhopig's). Tried with `tools/killtest` (in the notes): computations of 5 and
9 s finish, which rule 0 threw away after 1.4 s; one of 14 s is stopped after 10,146 ms, and the desktop goes on.

| Rule | A job is a hang when | After it |
|---|---|---|
| 0 | the command processor stands at the same place for 0.5 to 1.5 s, however busy the rest of the GPU is | that one job is lost |
| 2 | 10 s have gone while the GPU works, or 0.5 s in which nothing works | the waiting jobs of the same queue are lost too, so that the next one cannot take another 10 s |
| 3 | as 2, and also 2 s in which the GPU says that it works and nothing runs in it. Off: the tablet has to prove it first | as 2 |

Why: on 2026-12-27 (m3-log14, 1074 s) a page with WebGL in Chrome was stopped by rule 0. The status word, 0x00ec2405, says that the slices, where pixels
are shaded, and the second level cache were at work, with no geometry left to do and no fault. That fits a long shader as well as an endless one; the log
could not tell. The second address in that log, 0x0020108000000a06, was read from the wrong registers (A8xx has the size of each list between them): it was
0x100201080, its list read to the end. With rule 2 a job that was only slow ends with

`BALDUR GpuHang: fence N finished after more than N ms, ... the old rule would have restarted the GPU`.

The price of rule 2: the desktop stands still for up to 10 s when a job really never ends. A drawing that hung the chip (patches/nm213/0071) showed the same status word as a
long shader the whole time, so the word alone cannot tell them apart.

Rule 3 asks the chip's performance counters (`package/adreno840/GpuProgress.h`): instructions of vertex, pixel and compute programs, arithmetic, reads of the second level cache,
tiles that are filled, pixels that are copied. A chip that works moves at least one of them from one look to the next. When none has moved in four looks in a row, 500 ms apart, and
the command processor stands too, it is a hang. Qualcomm did the same for its chips before the A6xx, every 200 ms, and one look was enough. Counters that cannot be read, or that did not
run while jobs finished, decide nothing, and rule 3 is rule 2 then.

Rule 2 reads them as well, for the log only. Both of its lines, `... hangs: ...` and `... finished after more than ...`, end with what they did:

`its counters ran in 9 of 9 looks: compute 81234567 arithmetic 912345678; the chip's own detector is silent`, or

`its counters stood still in all of 20 looks; rule 3 says hung after 2003 ms; the chip's own detector says hung`

The detector is a part of the chip that counts clocks in which nothing moves; Linux restarts the chip when it speaks up, this driver only writes it down.

What proves rule 3, in a running system: `killtest 5 0` and `killtest 9 0` (honest long jobs) must end with counters that ran and without "rule 3 says hung"; `edgetest` with
`NATIVE_METAL_UNBOUND_MRT=0` in its environment hangs the chip for real and must end with counters that stood still and "rule 3 says hung after" about 2000 ms. Then
`sysctl -w debug.baldur_gpu_hang_rule=3` and the same once more: the long jobs finish, the hang is over after about 2 s. No line of everyday use may have both "finished" and
"rule 3 says hung": that would be an honest job that rule 3 throws away.

At each hang the log now has the process, its queue and, for the first three of a start, the words of both command lists up to the place where the
command processor stands. `python3 -I tools/read-gpu-hang.py logs/m3-logN/*/msgbuf.txt` shows them by name. Tests: `adreno840/gpu_hang_rule`,
`gpu_progress` (the counters), `gpu_hang_driver` (the patched driver on a model of the GPU), `gpu_recover`.

## Whose job comes next

The GPU has one line, first come, first served, and WindowServer stands in it like everybody else. `tools/ahead` (in the notes) hands in jobs of 4 ms and measures how
long a small job of another program takes: 120 ms with 32 of them in front. The whole desktop then stutters, the pointer with it.

`baldur-gpu-order=1` (`sysctl -w debug.baldur_gpu_order=0` in a running system: as before): a program's job goes into the line only when the GPU has less than 1 ms of work left. Until
then it waits in the kernel, in the order it came, asleep on the driver's lock (`package/adreno840/BaldurJobOrder.inc`). WindowServer never waits there. How long a job
will take is guessed from the program's last eight: the shortest decides when the GPU could run dry, the longest how much may stand in front of the desktop
(`JobOrder.h`). Many small jobs are therefore in the line at once, of large ones the running one and at most one more.

A game with one thread stands in that wait itself, and what it stands it cannot calculate: with five jobs a picture it came from 122.7 to 73.1 pictures a second
(`tools/ahead/gameloop`, and `glloop` for OpenGL, whose flush always waits until the job is in the line). So a program whose job finds the line empty after it had to wait gets a
longer lead: by the time the GPU stood still, at most by what its jobs had waited, 8 ms in all, and it loses 1 us of it each millisecond. Programs that keep the GPU busy never
get one, so the desktop's wait behind them stays short.

Measured on 2026-12-30: behind 32 jobs of 4 ms the desktop's job takes 6.5 ms instead of 131, 8.4 at most. Chrome scrolling next to such a program shows 142 pictures with 2 late,
not 51 with 46 late. Next to jobs of 12 ms it is 53 with 46 late: nothing interrupts a job that runs. The game loops keep their pace (122.8 and 122.3, 124.6 and 124.6, 84.5 and
83.3, 82.6 and 82.7 pictures a second, OpenGL the same), except one with jobs of 0.2 to 5 ms in turn: 122.8 and 115.1.

**Rule 2 (`baldur-gpu-order=2`, the everyday setting since 2026-12-30)** looks closer: how long a job will take is guessed from those of the program's jobs whose commands were as long, to an eighth, and
only when there are none from the last eight of all. Flutter hands in a job of 11 ms and then small ones of 0.05 ms for every picture. Rule 1 takes each small one to
be as long as the big one and holds it until the line is almost empty, up to 18 ms, with the program's thread in it. The desktop waits as long as with rule 1, behind
jobs of 0.2, 4 and 12 ms. A real game (Flutter, 3D, 2736 x 1434, four samples) went from 73 to 92 pictures a second together with the lock below, on a tablet at full
clock, and from 61 to 72 once the heat rule had taken it to 902 MHz. Each of the two alone brought nothing.

Jobs that wait have no fence yet, so fences still end in the order they were given, and a picture still reaches WindowServer only once its job is in the line. The other way,
a second line that the GPU changes to in the middle of a job, needs an order between programs that Metal does not tell, and a save area of 20 MB for each line.

`sysctl -n debug.baldur_gpu_waits`: how long programs' jobs waited, and WindowServer's took from handing in to done, since `debug.baldur_gpu_order` was written last. Tests: `adreno840/job_order` (a
GPU, games and a desktop on a clock), `adreno840/job_order_wait` (the waiting itself, with real threads).

**Who uses the GPU.** `sysctl -n debug.baldur_gpu_programs` lists each program's GPU time since the start (`package/adreno840/GpuUse.h`), also of programs that
write nothing in the log. `lab.sh` saves it with each round; `tools/gpu-programs.py EARLIER LATER` shows the shares between two of them. The times are the driver's
clock: jobs found finished together count for the first of them. `gpu-timeline=1` uses the GPU's own stamps (read by this driver since kernel 142; before,
the word did nothing here). `tools/check-words.py` tells which boot words of the docs and of `board.toml` nothing in a build reads.
`sysctl -n debug.baldur_gpu_long` lists the eight jobs that held the GPU longest since the start and the newest sixteen over 8 ms: when, how long, the time from
the program's call to the end, fence, parts and bytes of the command stream, clock level, and the program. UniXNU's driver always kept these rows; only a crash
record showed them. The fence is the one in the Metal driver's own reports, so a long job can be looked up there.

**What a program is told (`GPUStartTime`, `GPUEndTime`).** With `gpu-timeline=1` the ring has the chip's clock written before and after every job, the end one by
the event that comes when the work is done (`RB_DONE_TS`): a plain register copy came before that. `package/adreno840/JobTimes.h` knows how far the chip's clock is
from the processor's, from two things that are always true: no job begins before it was given, none ends after its end was seen. Each job narrows it down (to
within 6 us in the test); when the block was off and its clock began anew, so does this. The last 4096 jobs are kept, and a program can ask for its own
(call 65, answered without the driver's lock). The Metal driver asks when the program does (patch 0110): asking after every command buffer cost 20 us each, 8 % of
the clears and 4 % of the copies a second in a program of nothing but small jobs, and hardly any program ever reads the times. Without the boot word, or with a
kernel that does not know the call, the two times are the processor's as before.

**Activity Monitor shows it too** (menu Window, GPU History; columns "% GPU" and "GPU Time"). It asks `SafeEjectGPU.framework`, and that reads the registry: the
accelerator's `PerformanceStatistics` ("Device Utilization %") and, on every program's connection, `IOUserClientCreator` and `AppUsage` with `accumulatedGPUTime` in
ns. The driver works both out when somebody reads them (`GpuUse.cpp`; the calls come in with `scripts/build-baldur-adreno840.py`). Two things to know: a program
with several connections would be counted several times, so only its first one tells; and the framework skips every connection whose class does not descend from
`IOGPUDeviceUserClient`, a class of Apple's IOGPUFamily, which is not on this kernel, so the driver brings it, empty. Checked with `tools/live/gpureport.sh` and
`tools/gpuseen` in the notes' repository: the same numbers as our own meter.

## Locking a picture the GPU still draws

A program draws into an IOSurface, waits until its command buffer is *scheduled*, and locks the surface to read it. macOS promises that `IOSurfaceLock` waits for the
GPU. Here nothing told the kernel that the GPU was still writing, so the Metal driver reported such a command buffer as scheduled only when it was finished
(patch 0040), and with it every later one of its queue. Flutter waits until scheduled for each picture: its drawing thread stood still 17 to 26 ms at a time.

`baldur-surface-lock=1` (the everyday setting since 2026-12-30, `debug.baldur_surface_lock`) lets the lock itself wait, the way Apple's own drivers do it. The Metal driver names the surfaces a job writes
right after handing it in (call 64, `package/adreno840/BaldurSurfaceWrites.inc`), and the kernel makes a *device cache* the surface's current one. `IOSurface::lockSurface`
then asks that cache to put its pixels back, which here means: wait for the job's fence (`SurfaceWrites.h`). Who doesn't lock doesn't wait. The display and the
video encoder read surfaces without this lock and have waits of their own: the display for the picture it is about to show, the encoder for every job that was in the
line when the picture came (`support/BaldurVideoGpu.h`).

The other way round it is the same (Metal patch 0076): a program hands a job a picture in a surface and writes the next one into it. A lock for *writing* also waits for
the jobs that only read the surface, a lock for reading doesn't, as with Apple's driver on an M1 Pro. Before, the job saw the new pixels, 10 times out of 10.

If the kernel refuses a surface, the Metal driver waits for that job as before, so a picture is never half drawn. `sysctl -n debug.baldur_surface_locks` counts jobs, surfaces, refusals
with the last reason, and how long locks waited. Tests: `adreno840/surface_writes`; on the tablet `tools/live/surfacelock.sh` in the notes, which also shows what an
unfinished picture looks like.

## Displays that only exist in memory (`baldur-mirror`)

Screen Mirroring to a TV, Sidecar and every program that makes a virtual display (`CGVirtualDisplay`) show what another display shows. For each of their
pictures WindowServer has a surface copied by Apple's scaling chip, and where that chip's driver is missing QuartzCore logs "Failed to create
IOSurfaceAccelerator" and calls `abort()`: WindowServer ends, and the session with everything open goes with it. Real displays are not affected: for them
QuartzCore asks first and uses Metal instead.

With `baldur-mirror=1`, or `sysctl debug.baldur_mirror=1` while macOS runs (Y700.app: Try Out), the graphics driver brings a service of that class, and the GPU
does the copies, at any size: 8 and 10 bits a colour, half floats, and our compressed screen pictures (`MirrorRequest.h`). Turned and video pictures are
refused: the log then says `BALDUR Mirror: not copied because of ...`. It stays on until the next restart. `sysctl debug.baldur_mirrors` counts the pictures.
Not run on the tablet yet, so it is off.

* Only WindowServer may open the service.
* `BaldurGpuCopy.inc`: up to eight copies stand in the GPU's line at once, in an address space of their own. What a program reads afterwards waits for
  them ("Locking a picture the GPU still draws").
* Apple's own driver of that name is left out of the kernel, since two classes of one name stop it. Three functions of it that IOMobileGraphicsFamily
  needs are at the end of `BaldurMirror.inc`; the joining tool fails if one is missing (`patches/unixnu/0014`, `=bundle.id` in `board.toml`).

After the OnePlus Pad 2 Pro port, which had such a service first (percyHu1997). Tests: `adreno840/mirror_request`, `mirror_line`, `gpu_copy_driver`, `gpu_turn_packets`.

## The status page

A shared page tells every program which jobs are finished, so that a look at a fence costs no call into the kernel. UniXNU's driver filled it only for boards with two
rings; here it said "0 submitted, 0 retired" until patch `unixnu/0012`. Every look was a kernel call, and finished command memory waited for the next one.
`gpu-status-page=0` switches the page off.

## Page tables

Every program has a GPU address space of its own. `baldur-gpu-aperture` (default 1) asks the secure world once to let the GPU write its own page table
register, so it changes from one program to the next by itself; without that the processors do it and wait for an idle GPU each time. The driver tests
one change before it relies on it. Log: `BALDUR Gpu: page tables switched by the GPU itself`.
