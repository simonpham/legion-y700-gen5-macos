# Memory and system cache clock (`BaldurPower/BaldurMemory.cpp`)

Status 2026-12-29: on, follows the work, also downwards. Off without `baldur-mem`.

| `baldur-membench` | 1 (no requests) | 2 (follows the work) | 3 (highest) | Android |
|---|---|---|---|---|
| read, one core | 41.3 GB/s | 45.8 | 53.5 | 69.8 |
| read, several cores | 41.5 GB/s | 46.6 | 69.1 | 76.7 |
| write, one core | 19.6 GB/s | 21.9 | 29.6 | |
| copy, one core | 23.6 GB/s | 29.9 | 40.7 | |
| one access in 128 MiB | 170 ns | 153 | 138 | 90 |

**Whose request holds the memory up: the boot program's** (`baldur-mem-base=1`, on since 2026-12-29). A request only adds to the others, the highest counts. Until then the
memory never ran below 3187 MHz, whatever we asked for (424 reports in five days). The boot program had asked for that through this very interface (`MC0`, `SH0`, the
word 0x6119e3b3) and nobody took it back. PiPiGaui found it first, on the same model (R177a, b and i there). Now the driver asks for less in its place, and
`baldur-mem=2` really leads: 547 to 2100 MHz on the desktop. It never goes below step 3 of 9 with a picture on the panel and step 5 with one on a monitor.

| on battery, in turns, 29 December | the boot program's request stays | taken over | |
|---|---|---|---|
| picture on, brightness 0, desktop, 4 rounds of 70 s | 2330 mW (2376 2349 2360 2235) | 2203 (2332 2123 2188 2169) | -0.13 W |
| dark, 4 rounds of 70 s | 832 mW (816 883 792 837) | 765 (690 865 765 738) | -0.07 W |

Each second step ran 0.4 to 1 C cooler than the one before it, so a little of the difference is the tablet cooling down. **The message of commit 192753e says more (2274 to 2045
lit, 956 to 877 dark); that is wrong:** the "before" steps there ran at 3690 MHz, as the switch put back a round number instead of the boot program's exact word. Fixed: it now
gives back 0x6119e3b3, and the memory shows its old 3187 to 3194 MHz.

- `debug.baldur_mem_peak` is for measuring only: a fixed request.
- No late picture in the logs 69 and 70 with it on, no hang. Not tried yet: a real monitor.

**The GPU's request** (`adreno840/GpuClock.h`, `memory()`). The vendor asks for 12.4 GB/s with 902 MHz and allows 16.5 when the GPU needs it (`qcom,bus-freq`,
`qcom,bus-max`). Our driver took the most the clock allows whenever a finger or pictures in a row moved the screen, also with the GPU 1 % busy (m3-log9, 13, 14).
`debug.baldur_gpu_floors=1` and `2` now ask for the vendor's usual number, and for the most from 50 or 60 % busy on until it falls below 40 or 50; waiting for
the memory counts as busy. `0`, the default, asks as before. What it saves is not measured. The log's `bw=` is now the level that was really sent (it left out the
clock's limit: 11 was 9 at 902 MHz), and `memory asked for N MB/s on average` stands beside it.

**Open:** mode 2 stays far below mode 3, so its policy asks for too little or too late under full load. What mode 3 costs in power is not measured.

Android raises the memory (547 MHz to 5.3 GHz) and the system cache (350 MHz to 1.35 GHz) with the processors' clocks, their cache misses and the bandwidth.
In macOS nothing asked for the processors: the memory only runs as fast as the display and the GPU need it.

| `baldur-mem` | |
|---|---|
| 0 or absent | nothing; no register is touched until the sysctl asks |
| 1 | reads only: bandwidth and the memory's real clock in the log |
| 2 | requests follow the work |
| 3 | always the highest, for comparison |

`sysctl debug.baldur_mem` changes it while macOS runs, `baldur-mem-ab=<s>` takes 1 and 2 in turns.

- Requests: buses `MC4` and `SH5` of the command database, through request slot 7 of the RPMh interface at 0x18920000. The device tree reserves that slot for this
  (`qcom,dcvs-fp`), no other driver uses it. A request only adds to those of others; taking it back leaves things as they were before.
- What is asked for: `MemoryPolicy.h`, with the tables of the device tree (`qcom,memlat`, `qcom,llcc-ddr-vote`). Up at once, down after five calm looks (100 to 200 ms).
- Bandwidth: counter `qcom,bwmon-ddr` at 0x31091000, polled, interrupt off (`BandwidthCounter.h`, from the author's branch). Its register was taken whole before: 0x30000300 after
  48 MiB, where only 0x300 is the count, in 64 KiB; so it was never used. Now 16, 48 and 400 MiB are read when the driver starts. If the count is wider than 12 bits, the average
  between two looks is taken; with 12 bits, full at 256 MiB, the highest of the counter's own windows of 2 ms since the last look. If neither fits, the clocks decide alone.
- `sudo sysctl debug.baldur_mem=1` starts the driver while macOS runs, without the boot word: then the log has the traffic and the memory's real clock every 20 s.
- Real clock: 0x310ba050 holds the memory clock's period in picoseconds.

Log (`BALDUR Memory:`): `tried: A MHz, asked for the highest (answered) B MHz, taken back (answered) C MHz` says whether the memory follows. Then a line every 20 s.

Measure: `/private/var/ngpu/bin/baldur-membench` (bandwidth and access time). The same source builds for Android, see its first lines.

Facts from the published Linux drivers for this SoC (dcvs_fp, bcm-voter, bwmon, clk-debug) and this tablet's device tree; the code is written anew.

## The system cache (`baldur-llcc`)

Between everything on the chip and the memory stands a cache, the LLCC. A client uses it only through a slice of its own, and somebody has to switch
the slices on when the system starts. Android does; under macOS nobody did, so every access went to the memory. `package/BaldurPower/BaldurLlcc.{h,cpp}`
does it, taken from the port author's 074ea44 (juniorWee/y700-gen5-macos).

| `baldur-llcc` | |
|---|---|
| absent, 0 | nothing is touched, not even read |
| 1 | the slices are read and logged |
| 2 | the processors' slice (5120 KiB), the page tables' (768) and the write cache (512) are on |
| 3 | the GPU's (5632) and its page tables' (512) too, and the GPU's traffic carries the slice's number, again after every rest of the GPU |
| 4 | what Linux switches on at its start on this chip: the three of 2, and 17 (CPUSSMPAM, 2048 KiB), 26 (MDM_PNG_FIXED, 256), 30 (LCPDARE, 128), 32 (CPUSS_OPP, no room of its own). Not the GPU's: Linux's driver gives those back whenever the GPU rests. For the sleep without the main supply |

`baldur-llcc-island=1`, alone or with any level: the audio DSP's slice (ISLAND1, number 12, 7936 KiB), with the values of Linux's `kaanapali_data`. Only set up, as Linux and the vendor do: the audio DSP switches it on itself. (Until 31 December we switched it on, too; with the GPU's two and the other four on there was no room and it stayed off.) Needed before the
chip's main supply may go off in a sleep (`docs/baldur-sleep.md`). Off, not run yet.

**Off here until this tablet has run it.** The author ran 2 and 3 on 28 December, 880 s each, on the same model: the hypervisor let every write through,
the slices were still on 90 s later, one access of 24 MiB took 37 to 43 ns instead of 86 to 95, several cores read 7 % more, a glass window made 3 to 4 % more
pictures. Nobody has measured what it does to the battery: each access that the cache answers is one the memory does not have to, so it should be less power
in use. Not known either: whether the slices survive the screen being dark for long.

- It writes within the first seconds only: once the audio DSP runs, a write ends in an SError.
- Should the hypervisor refuse a write, the tablet starts anew, which from slot a means Android. The last line of the kept log then names the slice.
- With `baldur-mem=1` the memory's clock follows a counter behind the cache, which does not see what the cache answers, and asks for too little (6 to 17 %
  less bandwidth). `baldur-mem=2`, the setting here, also goes by the processors' clocks and is not affected.

What to read in the log: `BALDUR Llcc: slice N is ON`, five of them, the same again under `90 s later:`, and 65 registers checked for the GPU instead of 63.
Test: `package/BaldurPower/tests/llcc_slices.cpp`.
