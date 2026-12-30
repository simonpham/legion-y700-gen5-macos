# baldur-video: hardware video decoding on the Y700 Gen 5 under macOS

Status 2026-12-24: **H.264, HEVC, VP9 and AV1 work on the tablet** through VideoToolbox, HEVC in 8 and 10 bit and up to 4K: six test clips came out bit for bit
as from software (log 55), at 296 pictures a second in 4K and 618 to 978 below that. 18 test programs pass on the Mac against models. Before that, another port ran
this core with the same firmware file on the same tablet model (MiaM1ku, two pictures of 4K 10-bit HEVC through VideoToolbox; its own status file still
says "debugging"). Package `package/BaldurVideo`, archive `libBaldurVideo.a`, build `scripts/build-baldur-video.py`. `baldur-video` is 0 unless a boot
argument says otherwise.

The code is for H.264, HEVC, VP9 and AV1, up to 16 sessions; what works is said above. **Encoding works since 30 December** (`baldur-video-enc=1`, on): H.264
and HEVC, HEVC also in 10 bit; about 190 to 230 pictures a second in 1080p, 73 to 83 in 4K ("Video for sandboxed programs and the encoder").

## Where it comes from, and the licence

Base: yzddmr6/onepluspad-2pro-macos (SM8750, the mature version). On top: MiaM1ku's SM8850 changes. MiaM1ku's tree alone is an older state of the same
driver, without the later fixes for seeking, direct output and session handling; iceland's has GPL parts and no sign of having run. Details: `UPSTREAM`.
BSD-2-Clause-Patent, the TrustZone client MIT, and **`VideoGeometry.h` is GPL-2.0-only** (Linux's buffer sizes): matters if a kernel is passed on.

## Boot arguments

| argument | effect |
|---|---|
| `baldur-video=0` or absent | nothing: no thread, no log |
| `baldur-video=1` | looks: clocks, the core if it is on already, the SMMU's entries. Loads only |
| `baldur-video=2` | gives VideoToolbox the decoder; the hardware stays off until a program opens it |
| `baldur-video-step=2..5` | with `=2`, once before that: 2 power on and off; 3 + firmware; 4 + handshake, SMMU, sleep and wake; 5 + one built-in H.264 picture checked by SHA-256. A failure is logged and VideoToolbox is not told |
| `baldur-video-vt=0` | ready but not given to VideoToolbox; `sysctl kern.baldur_video_vt=1` does it later |
| `baldur-video-idle-ms=1500` | sleep this long after the last picture |
| `baldur-video-enc=1` | offers the encoders too (in the everyday words since 30 December) |
| `baldur-video-plugin=0` | leaves out the plug-in for programs in a sandbox (kernel 121; shown when absent, and in the everyday words since 29 December) |
| `baldur-video-watch=1` | a thread held on core 5 looks on: when a core waits over 20 ms for a register, it leaves the state of the decoder's clocks, PLLs and power switches in the trail of the panic that follows. `debug.baldur_video_watch` |
| `baldur-video-fix=1` | the corrections of 26 and 27 December from yzddmr6's tree (kernel 124, not run yet; absent: as before): last section |
| `baldur-lab-video=1` | with `baldur-lab=900`: the test round for all of this, `video_round` in `lab.sh` |
| `baldur-video-delay=<s>`, `-cycles`, `-hold-ms`, `-resumes`, `-stop`, `-mmcx-floor`, `-cc`, `-smmu`, `-carveout`, `-repeat`, `-samples` | upstream's; also as `sm8750-video-...` |

## Firmware

`vpu40_2v.mbn`, from the tablet's `/vendor/firmware` (2474696 bytes, SHA-256 `2e6f3df0...b5ce44`), private in `local/video-fw`. The build script puts it
into the archive, as Wi-Fi's; TrustZone checks its signature. Without it the driver reads `/Library/Firmware/BaldurVideo/vpu40_2v.mbn`. The archive and
`build/baldur-video` therefore hold Lenovo's file: not for passing on. `vpu40_2v_v1.mbn` is for the first chip revision and not used.

## How VideoToolbox finds it

On a virtual Mac, VideoToolbox looks for the IOKit class `AppleVideoToolboxParavirtualizationDriver`, opens it (type 0) and sends requests as messages.
The driver provides that class. What this needs:

- `kern.hv_vmm_present` = 1, for sandboxed programs: Apple's sandbox rules open this class only on a virtual Mac. The kernel says 1 here.
  VideoToolbox itself does not read it. `vmm-hide` hides it only from the daemons it lists, and does not touch the sandbox's own check.
- `com.apple.iokit.IOSurface` as prelink root: in `board.toml` already. No other Apple kext, no patch.
- Nothing in user space, except for programs in a sandbox (last point here).
- **A program asks once.** One that asked before the driver started keeps decoding in software until it is started again. As the last of the late
  drivers it starts about 110 s after macOS (`baldur-drivers-late=50` and the pauses of the others); once proven it should start early.
- Programs with a sandbox of their own that does not allow this class (yzddmr6 names Chrome, Firefox and App Store programs) need a plug-in in
  `/System/Library/Video/Plug-Ins`. Kernel 121 has it, proven on the tablet on 29 December: "Video for sandboxed programs and the encoder".

## Power

Off until the first decoder. On: MXC and MMCX by need (never below 384, what the display asked for at boot), the multimedia bus MM1, GCC's video branches,
VIDEO_CC with four PLLs and five domains. 1.5 s after the last picture, also with a paused player: firmware asleep, everything off, MM1 off, MXC/MMCX back
at the display's level. No DDR bandwidth is ever voted; that keeps the promise about DDR and is a risk for 4K at 60 pictures a second.

### The stops of 28 December: 1 us of reset was too short

On 28 December the tablet stopped twice at the first piece of a film: 2 ms after it the decoder no longer answered, then the sound's processor, the battery's and the Wi-Fi
chip's interrupts fell silent, one after the other, and the kernel panicked. It happened only when the decoder had been switched off since the last film, and only while the
rest of the chip was quiet (all power savings on, nothing else running), about once in fifty times.

**The cause.** The last thing of every power-off are four resets: the clock branches of the decoder's two ways to the memory and of its two free-running clocks. Linux holds each
for 1 us, one after the other, and this driver did the same. Qualcomm's own driver for this chip (`msm_vidc_iris4.c`, `__power_off_iris4_controller`) holds all four
together for 400 to 500 us. Such a reset needs beats of the clocks on both sides of a bridge, and in a quiet chip the memory's network runs slowly. A bridge that came out half
reset looks well until the next film's first access, and then it blocks the network that the decoder shares with the others.

**Measured** with `tools/live/dectest.sh` of the notes' repository: one start of the decoder a second, switched off in between, all savings on.

| The four resets | Starts | Result |
|---|---|---|
| 1 us each, one after the other | 7, 8, 20, 27, 30, 36, 52, 83, 177 | stopped every time |
| all four together, 1 us | about 285 | stopped |
| **all four together, 400 us** | 300, 300, about 290, 300 | **never** |

What it was not, each tried on the tablet: the requests for the way to the memory (SH1, SH0, MC0, ACV), the supplies' levels, the reading of the decoder's status every
millisecond, waiting for all parts of the codec at the power-off, the bus settings that only Qualcomm's driver writes, ARCG_CONTROL. Their switches are gone again.
The way to it: the kernel's record of which register each core waits for, and `baldur-video-watch=1`.

The test (`bringup_host`) has the rule in its model of the chip: a reset that is let go before all four stood together for 400 us is an error, at every power-off of every case.

### Three films at once: the kernel's addresses, not the decoder

Chrome's second 4K film was decoded by the processor (185 to 272 % CPU). `VTDecompressionSessionCreate` answered -12913, our "busy". Two or
three films fit at once and never a fourth, in 4K as in 1080p, whatever the codec: 2 of 4 in 4K just after a start, 3 of 6 in 1080p later. The
driver's budget (16 sessions, two 8K frames) and the decoder's address range (1,532 MiB, a 4K AV1 film takes 312) had room.

The kernel had refused the memory, with 3.4 GB of it free: `kmem_alloc: failure 14: size 0x6600000 flags 0x10080 result 3` is
`KERN_NO_SPACE` for the range `KMEM_RANGE_ID_DATA_SHARED`. This kernel has 38-bit pointers, and that range has 1,862 MiB of addresses for all
shared buffers of all drivers. A request of up to 128 MiB costs more than its size: guard objects round it up to a power of two and take two of
those (`vm_map_store.c`, `VMGO_SMALL_CONFIG`), so the 102 MiB of a 1080p film took 256 MiB of addresses. While films played, nobody else could
get a large buffer either.

An arena is memory for the firmware: reference pictures, line buffers, motion vectors. The processor touches only the input buffers, and a raw
picture when it goes to the program as a copy. So the arena now has no addresses in the kernel (`IOBufferMemoryDescriptor` without a task,
wired by `prepare()`), and `Bringup::cpuView` maps single buffers: the input ones when a session opens (an encoder's raw pictures too), a raw
picture when it is first copied. These views come from IOKit's own map (1,536 MiB, 96 MiB at most each). `Layout` has no pointer to the whole
arena any more, each `Buffer` has its own `cpu`. `tests/bringup_host.cpp` opens four 4K films against a model of that map.

### A film beside a player that fills its buffer

With that fixed, four 4K films from four programs played (2026-12-28, image day5; a fifth has no room in the decoder's address range), six at 1080p as well, and Chrome's second 4K film was still
decoded by the processor, at 295 % CPU. The driver took Linux's rule (iris): a new film is refused when all films together ask for more than 8K60, counted by the pictures handed
over in the last second. A player that fills its buffer hands over far more than it shows. Measured with `decstart` (SPEED=): one 4K60 film fed at up to twice its speed, a second one starts;
at 2.2 times, it is refused. Chrome feeds that fast at every start and every change from 1080p to 4K.

Qualcomm's own driver for this chip never refuses a film for the load (`msm_vidc_check_core_mbps`): only encoders are, by the sum of the encoders. So does this one now. The
limits on sessions, on pixels in all frames (two of 8K) and on memory stay, the clock still follows what is handed over, and a refusal names its reason in the log ("V11 session ... refused").
Not taken over: Qualcomm gives a film beyond 8K60 a lower priority, here all films share alike. `tests/load_host.cpp` has Chrome's case.

### The surface for a picture is taken while the program tells us

For each picture the driver asks the program for a surface (`Dbuf`), and the answer brings a number. The number was only noted, and a worker looked the surface up later. By then
nothing promises that it still exists: with eight films at once, one of 24 lost its picture 140 and every one after it (log 47: `surface 10 refused`). AppleAVD and Apple's
paravirtual decoder look it up inside the program's own call and hold it from there; now this driver does the same (`holdNamed`, `Sm8750VideoVTHost.cpp`). A surface that
cannot be found costs its own picture at most, and the log says why it was refused. Host test: `vt_dec_host_session`, `namedSurfaces`.

### One program's film got another program's picture

That was not the cause of the lost pictures. With eight programs at once, 9 of 192 films still failed (log 49), and IOSurface's own line said why: the number was known, but it was
another program's. The user client kept the last 32 messages in a list for debugging, wrote the numbers of a message's surfaces into it and **read them back from there**. Each
program has its own lock, the list has none: two programs in the same entry, and one got the other's number. The count was shared as well, so the numbers could run past the end of
the list's array and of one on the kernel's stack. The numbers now come from the call itself and nothing reads the list. Test: `vt_user_client_host`, the real file with eight
programs at once; the old code stops there at the array's end.

Two more faults made it worse than one lost picture:

- **The film was then one buffer short.** Every picture brings one buffer for the decoder along. When the program had no surface for a picture, the driver borrowed the next one's, and
  that one had none any more: the film ended there (`first-error stage 75`), or its last picture never came. Now one picture goes without, with an error, and the rest is
  shown. Test: `vt_dec_host_session`, `onePictureWithoutSurface`.
- **One waiting film took all others with it.** Five seconds without a picture counted as a dead firmware, so the decoder was switched off for all eight. A film may wait because
  it lacks a buffer. Now it is closed alone (`kErrStalled`); only when the firmware does not answer that either, the decoder goes. Test: `stream_host`, `stalledTests`.

## Board differences

Lines: `hwinfo/live.dts`. "Base" is SM8750.

| what | base | ours | where |
|---|---|---|---|
| core | 0xaa00000, VPU 3.5, 4 pipes | **0x2000000**, 0xf0000 bytes, VPU 4.0, **2 pipes** | 38957 |
| interrupt | SPI 174 | the same (INTID 206), level | 38968 |
| VIDEO_CC | 0xaaf0000 | **0x20f0000**, 4 PLLs, 5 domains (controller, codec, vpp0, vpp1, apv) | 9572, `power-domain-names` 38957 ff. |
| GCC AXI1, XO | 0x32028, 0x32038 | **0x3202c, 0x32040** | not in live.dts: Linux gcc-kaanapali |
| streams, not secure | 0x1940, 0x1947 | **0x1940, 0x1943, 0x1944, 0x1a20**, no mask, coherent | 38987, 38998 |
| SMMU ACTLR | | 0x103 for them | 25776 |
| firmware memory | 0x9c300000 | **0x9a600000**, 8 MiB | 562 |
| RPMh | DRV 2 at 0x16520000 | DRV 2 at **0x18920000**, version 4 (read by the Wi-Fi driver) | 7700, 7710 |
| rails, command database | mxc, mmcx; 0x81c60000 | the same | 7846, 7880; 423 |
| firmware | vpu35_4v | vpu40_2v, PAS 9 | |

## What the log shows

Lines begin with `BALDUR Video:`. Each `stage N:` line of the first bring-ups is on flash before the stage starts: **if the machine stops, the last one
names the step.** Good:

    start: baldur-video=2 step=5 ... firmware-in-kernel 2474696 bytes ...
    summary: ...                                         (what was on before)
    step 5: writes start here ...
    stage N: ...                                         (rails, clocks, domains, firmware, SMMU, handshake, picture, off)
    smc: ...: ok (...)                                   (TrustZone)
    step 5 ok: V4 ok: kernel AVC decoded 1 checksum PASS ...
    step 5: ... power off, memory freed
    VideoToolbox service published (0) ...
    vt user client opened by pid N                       (a program asks)
    core up for the first session: V5 native core ready ...
    vt: worker close session ... status 0 ... / vt: copy stats session ... zc-frames N ...
    idle: asleep, power and votes off, sessions kept N

Bad: `FAILED at stage N: <why>` with `failure raw:` lines (the registers, only of blocks that have power); `step FAILED`; `rpmh: FAILED`;
`core FAILED: ... out of service`. After a failure that ended with everything off, the next decoder tries again, three times a boot. Otherwise programs
get "not available now" and decode in software. `ioreg -c BaldurVideo -r -l` has `baldur-video-stats`, `-bringup`, `-diag`, `-first-error`.

## Test without a person

`package/BaldurVideo/userland/build.py --out DIR` adds `bin/baldur-video-test` and four clips (4 MB; drawn and encoded on the Mac: H.264 720p, HEVC 1080p,
HEVC 10-bit 1080p and 4K, 60 pictures each). The program asks for the hardware decoder and compares every sample with macOS's software decoder. Per clip:
all pictures, speed, a pause of 3 s in the middle (sleep and wake), two sessions at once, a start from the second key picture. Last line:
`video test: all ok`. On the Mac all of it passes with the Mac's own decoder. `tests/run.sh` also sends the clips through this driver's parsers.
VP9 and AV1: macOS has no encoder for them, so a Chromium browser makes the clips (`userland/make-clips/`: `get.py` serves `make.html`, `pack.py` writes the `.clip` files). They bring
the browser's check sum of every picture along; on a Mac with an M3 its own hardware decoder gives the same pictures.

Order: 1. `baldur-video=2 baldur-video-step=5` with the test in `lab.sh`. 2. the same without `step`. 3. a film in QuickTime Player, by hand: seek, pause,
full screen, sleep.

## Not verified

- All of it on the tablet. TrustZone accepting PAS 9 from this kernel, the SMMU under Gunyah with four streams, the interrupt, the clock plan.
- That slot 0 of the RPMh interface is free enough: USB uses it once at its start without the shared word; the driver waits 100 ms for it.
- 4K at 60 pictures a second without a DDR vote. VP9 and AV1 on this core. More than two sessions. QuickTime Player.
- System sleep with an open decoder: the core is off by then if nothing played for 1.5 s; nothing handles a sleep in the middle of a film.
- Protected films (FairPlay) are refused.

## Video for sandboxed programs and the encoder

**The plug-in for programs in a sandbox runs on the tablet** (29 December, image `vplug1`, kernel 133): `baldur-video-test --sandbox` decodes all four clips
(H.264 720p, HEVC 1080p, 10 bit, 4K 10 bit) on the chip through `VTDecoderXPCService`, 24 of 24 checks, no picture different from the software decoder; 606, 976, 964 and
294 pictures a second, as fast as without a sandbox (639, 987, 967, 279). Programs without a sandbox are as before, YouTube in Chrome started 3 of 3 times. Not tried: a real
App Store program and Firefox.

**The encoder works on the tablet since 30 December 2026.** `tools/live/encoder.sh` (in the repository around this one) runs eleven cases, every film is right:

| | pictures a second | the whole tablet, on battery |
|---|---|---|
| H.264 1080p by the processors, for comparison | 65 | 10.0 W |
| H.264 1080p | 194 | |
| HEVC 1080p / 10 bit | 194 / 228 | 3.6 W |
| H.264 4K / HEVC 4K | 76 / 83 | 3.9 W (HEVC) |

At rest the tablet takes 1.6 W with the screen at its darkest. After 90 s of 4K HEVC the battery was still at 37.3 °C. The bit rate asked for is met within 3 %; at 1 Mbit/s it is
1.2 to 1.4. The quality is the software encoder's (36.3 against 36.4 dB in the worst picture).

### Programs in a sandbox

App Store programs and the media processes of Chrome and Firefox may not open the driver. VideoToolbox then asks Apple's `VTDecoderXPCService`. That service may
open the driver, but skips every decoder it calls paravirtualized, ours included, unless one is asked for by name. So there is a small plug-in:

1. `BaldurVideoService.bundle` (`userland/service`, built by `userland/build-service.py`) is listed as an ordinary hardware decoder for the four codecs. Its rating is
   300, below the driver's own 400: a program that may open the driver keeps doing so itself.
2. When the service picks it, it asks for `paravirtualized:org.baldur.sm8750video.decoder.<codec>` and hands that decoder over. If the driver is not there, it says "not found".
3. VideoToolbox takes a plug-in without Apple's signature from `/System/Library/Video/Plug-Ins` only. The boot files put it into `/private/var/ngpu/video`, and the kernel
   shows that directory there, read-only and in addition to Apple's (`patches/xnu-12377/0134`). Only when this start's boot files carry it: a copy that an older image left on
   the Data volume is not shown.

Its list of codecs, profiles and levels is made from the driver's own code at every build, and the build stops if the names differ. The way is yzddmr6's
(`userland/video-service`); olivezane (`0953c30`, `7cc1b91`) has it running on an OPPO Pad with all four codecs and Firefox. There, H.264 went from 35 to 23 % of a core, HEVC from 52
to 23, VP9 from 34 to 24, AV1 from 36 to 24. **Olivezane's first start with it ended in a restart after about 40 s that nobody explained** and that did not come back.

A program that asked for a decoder before the driver was there (about 110 s after macOS) stays with software until it is started again, also through the service.

### HDR films

macOS reads an HDR film's picture through one Metal texture of a private format, 540 (8 bit) or 543 (10 bit). Our Metal plug-in did not know them, gave no texture, and the film stayed
black. `patches/nmhdr/0008` adds both, after olivezane `ef9ea1e`. The order of the channels (red Cr, green Y, blue Cb) was measured on this Mac's Apple GPU, for
8 and 10 bit. The plug-in is `work/nmhdr`: the series in use with this one patch; its shader cache stays valid.

Olivezane found two faults in the driver's handling of picture buffers at the same time: every buffer kept until the session ends, and one refused buffer making all later ones
fail. **Ours has neither**: a buffer is held from the reply that names it until its picture is out, and a refusal ends that session with a line in the log
(`vt: surface N refused to pid ..`).

### The encoder

Read against the Linux driver and against ht94911's `UniXNU-nezha`, a port to a phone with this chip, whose README reports HEVC encoding as tried on the device (it says nothing of H.264).
**As it was, it would hardly have started** (concluded, not seen): the firmware works out how large each buffer must be and refuses to start when one is smaller.

| Fault | Before | Now |
|---|---|---|
| BIN buffer halved, which Linux does only for more than two pipes. We have two | 10.7 MB at 1080p, 42.9 at 4K | 20.8 and 83.1 MB |
| BIN, and COMV for HEVC, worked out from the picture instead of the size rounded up to whole blocks | 1080 lines | 1088 |
| COMV, NON_COMV and LINE below the vendor's values for this chip, as nezha has them | HEVC at 4K: 1.8, 0.46 and 2.13 MB | 8.4, 6.5 and 2.14 MB |
| Bit rate, peak rate and distance of key pictures sent to the output's port | the firmware may ignore them | to the input's port, as Linux does |
| Everything sent at once, then one wait for both starts. Nezha found that this chip's firmware drops a bit rate that comes before the input has started | bit rate possibly lost | input's settings, start, answer, then the output's |

No fault found in: the layout of the buffer message (16 words), the property numbers and types, the stopping order, the levels. B pictures must stay at 0, or this firmware stops.
The host test `tests/enc_host.cpp` now holds the sizes against figures that do not come from this code (Linux's own helpers, and nezha's), checks that everything up to 4096 x 2160 in
10 bit fits the 256 MiB of a session (it does, with nothing to spare), and compares all 38 commands of a start with a list written from Linux: number, port, type, value, order.

**It waits for the picture (30 December).** A program sends a picture when its drawing is submitted, not when it is done. The encoder copied it at once, so an export that scales or
colours its pictures on the GPU could get half of one. Now it keeps the number of the GPU's latest job when a picture arrives and copies only after that job, 250 ms at most
(`support/BaldurVideoGpu.h`). `tests/vt_enc_host_session.cpp` has a GPU that is still drawing; without the wait it fails. A line `vt: the GPU was not done with a picture` in the
log means the 250 ms were not enough.

**A refusal ends one session, not the chip (30 December).** If the firmware refused an encoder session, the driver switched the whole video chip off, and every film on the screen
stopped with it. Now it closes only that session, as the decoder already does: STOP for the ports that were started, then CLOSE. Only a system error, a watchdog, a memory fault or no
answer still switches the chip off. The way is upstream's; `tests/enc_host.cpp` goes through 15 cases for both chips. In the log: `V11 native enc close session … result 0 error -19`.

**The firmware starts with the first picture (30 December).** A program asks to "prepare" before it has a picture. The driver started the firmware then, told it "limited range",
and corrected that when a full-range picture came (`420f`, what cameras give). Whether this firmware takes a correction after the start is not known. Now it starts when the first
picture is there, and with that picture's range. Programs that never ask to prepare always took this way. A film that changes its range in the middle still sends the correction.

**Quantiser limits: only when a program asks for a quality.** Nezha always sends the widest range, 1 to 51, for low bit rates. At 1 Mbit/s this
firmware makes good films without it. The setting that nezha calls critical, rate control by time stamps switched off, we send as well.

**The test** is one command, `tools/live/encoder.sh` (in the repository around this one): eleven cases from the software encoder to 4K, H.264 and HEVC, 8 and
10 bit, limited and full range, 12 and 1 Mbit/s. It stops at the first one that goes wrong. `tools/live/encoder.sh mac` runs the same on a Mac: all eleven right with Apple's
encoder, and a film with the wrong range is found.

Open: the 10-bit sizes have no second source.

Without this encoder macOS has only a very slow one for HEVC: `hevc.vcp` made 4 to 5 pictures a second at 1080p on this Mac.

### The test programs

`baldur-video-test --sandbox` is the comparison above from inside a sandbox that forbids the driver. It enters the sandbox first: a program that has asked VideoToolbox once
keeps the answer, and the result would mean nothing. `baldur-film-test` makes a long film from a short clip (`--long`), encodes with one kind of encoder and no other
(`--encode`, HEVC or H.264, limited or full range), reads two films back with the software decoder and compares every picture (`--compare`), measures watts while a command runs (`--meter`), and tests the HDR formats and
a movie layer (`--layers`). **`avconvert` copies a film that already has the wanted codec and size**, so an HEVC source would pass without any encoder; the
round therefore starts from H.264 and from 4K, and `--compare` calls a copied film a failure. On this Mac all of it passes with Apple's hardware.

## Corrections of 27 December, `baldur-video-fix=1`

Status 2026-12-27: **built (kernel 124) and tested on the Mac, never run on the tablet.** From yzddmr6/onepluspad-2pro-macos, whose driver this one comes from; the patch is
`work/drivers/video/patches/0001-baldur-video-fix.patch`, the commits stand in `UPSTREAM`. Without the word every path is the old one.

| What went wrong | What the word does |
|---|---|
| A program that closed a film while pictures were on their way hung for ever; in Chrome all other films stopped with it, because one thread closes them all | `dinv` (VideoToolbox's "end this session") first completes every frame, waits until the program has taken them, ten seconds at most, and answers then |
| HEIC pictures made of tiles did not decode in hardware | The first message to the program has room for its property list (2048 bytes, 1024 were too few) |
| The first film after a start brings the whole video core up on what is left of the calling program's 16 KiB kernel stack | It happens on a kernel thread of its own. Measured here from the object files: our driver alone needs 10,096 bytes. The log says how many were left: `core: starting for session … with … bytes of stack left` |
| A film whose container names another size than the stream was refused | Only the codec has to match |
| An editor's request for a key frame was not seen; HEVC levels below 3.1 and above 5.2 were refused as encoder settings | The right name; all thirteen levels |
| A surface that IOSurface would not lock was written all the same | It is left alone, and the picture reported as failed |
| A session that had ended with an error could take the core with it when it was closed | It closes, the core goes on |

The first of these was reworked after a review by a second model (GPT-6.3 Astra, 27 December): in yzddmr6's form a program that does not answer, answers twice, or drops the session while it waits
could still leave a caller hanging, and a full message queue lost the last pictures. New here: every answer is matched to its own request, the wait has an end, a full queue is tried again for two seconds.
What stays: a program that empties its queue for none of that time hangs itself, as without the word.
`tests/vt_dec_host_session.cpp` has a case for each.

The round: `performance.md`, "The community's fixes of 27 December".
