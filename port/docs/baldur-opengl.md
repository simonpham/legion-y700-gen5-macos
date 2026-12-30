# OpenGL on the GPU

Sources: this Mac's system (macOS 27.2) and the local 27.3 image, logs lab20 to lab55, our sources, a rig on the Mac.

**Status 2026-12-30: it works, and is on.** `baldur-gl-test` on the tablet: "OpenGL works ON THE GPU", all 18 drawing checks right, 1000 draws in 2.7 ms. `baldur-gl-window`:
"windows work", with the right colours. `baldur-gl=1` is in the everyday line since then. Real games are still to be tried.

**The first run, 24 December (log 55):** `registry` and `renderers` name the Adreno, contexts 2.1, 3.2 and 4.1 come up, 1000 draws take 10.8 ms, windows work. 11 of
12 checks are right. **Depth was wrong:** 0.5250 and 0.7000 were read back where 0.05 and 0.40 belong, z * 0.5 + 0.5 done twice.

**The cause, and the change.** Apple's renderer hands every vertex shader a word of options. On an Apple GPU bit 10 is set and the GPU takes OpenGL's
range from -1 to 1 as it is; for every other vendor the bit is missing and the compiler adds `z = dot(z, w, 0.5)` to the shader. Our viewport makes that change already.
`patches/nm/0007-opengl-depth-once.patch` sets the bit. On the Mac, in the rig, none of the 64 vertex shaders of `gl-wide.c` has the addition any more. The renderer's own quads
for clears and copies bypass the viewport and stay as they are.

## Without the switch

OpenGL works, but the processors draw it (Apple Software Renderer). CGL asks each accelerator for `IOGLBundleName`; ours has none, so CGL never looks for a hardware renderer.
In the logs Safari, Chess, Photos, Photo Booth, nsattributedstringagent and WallpaperLegacyExtension open Apple's software renderer.

macOS has one hardware renderer, AppleMetalOpenGLRenderer. It draws through any Metal device. Our plug-in (NativeMetal v2, not metal2vulkan) already has what it needs, except for one wrong answer (nm/0005).
So no wrapper like BaldurMetalGL: that one belongs to the older plug-in and would replace `MetalPluginName` for every program.

## The changes (all merged)

| patch | where (`patch -p1`) | switch | default |
|---|---|---|---|
| nm/0005-opengl-mipmaps | goes to patches/nm/, needs a new bundle | `nm-gl-mipmaps=0` switches it off (first boot line; or `NATIVE_METAL_DISABLE_GL_MIPMAPS=1` for one program) | on |
| nm/0007-opengl-depth-once | goes to patches/nm/, needs a new bundle | none | on |
| 0001-opengl-through-metal | src/UniXNU-baldur | `baldur-gl=1` in `baldur-boot-args` | **on** since 30 December |
| 0002-gl-test-in-the-image | src/UniXNU-baldur | none; adds a tool and one report, `opengl.txt` | - |

Do not set `baldur-gl=1` with a bundle without nm/0005: `glGenerateMipmap` then ends the program. The other way round is harmless.

- **0001** sets `IOGLBundleName = AppleMetalOpenGLRenderer` on the accelerator. Off, the accelerator is the same as before.
- **nm/0005**: our textures answered YES to `canGenerateMipmapLevels`. The renderer then takes a processor path that is only an `abort()` in macOS 27. Apple's driver always answers NO; now ours does too.

## What it can change for programs that do not use OpenGL

- The key's name is in one library of the shared cache only, libGFXShared (OpenGL.framework). Metal, IOGPU and SkyLight do not have it.
- **It is not only games**: the six programs above start OpenGL by themselves and get the new renderer too. That is why 0001 was off until it was tried.
- WindowServer: SkyLight can start OpenGL at boot (`CGXInitializeGL`). On the tablet it seems not to: GLEngine is not among WindowServer's images in the samples of lab50 to lab53. Check this again after the first start with the switch.
- nm/0005 acts in every process, but only on that one question. Metal.framework refers to it as well; I did not find out what for. It gets the answer Apple's driver gives.

## How it was checked

- `experiments/opengl-rig/rig.sh`: our plug-in as an Adreno 840 with its mock transport, under Apple's own OpenGL renderer on the Mac. Calls, shader compiles and A8XX packets are real, the picture is not.
- 2.1, 3.2 and 4.1 contexts come up. `gl-wide.c` (41 features, all fine on the Mac's own GPU): 4 abort without nm/0005, none with it. No unknown selector, no refused packet stream.
- The packets of the draws have OpenGL's depth range (-1 to 1) and the picture the right way up.
- The renderer's code is the same in 27.3 (26C5035r) and 27.2, instruction for instruction. Its shader libraries were built anew; those of 27.3 were not tried.
- 0001 compiles with build-baldur-adreno840.py (placeholder firmware): 0 missing symbols, same imports as before, check-pac clean. 0002 builds with build-baldur-desktop-tools.py. nm/0005 compiles with the bundle's flags; the whole bundle was not built.
- `baldur-gl-test` on the Mac: right on its GPU and on the software renderer, reports a crash, a hang and wrong pictures, and ends after 19 s even if everything hangs.

### Windows (24 December)

`experiments/opengl-rig/rig-window.cpp` answers the plug-in's surface calls in place of the kernel, with the rules of UniXNU's `NativeAdrenoPublish.cpp`. `baldur-gl-window` then
opens a window the way games do (NSOpenGLContext on a view: GLFW, SDL) and one with NSOpenGLView, draws ten frames in each and changes the size in between. Through
our plug-in: right sizes before and after, every framebuffer complete, both pictures given back at the end, nothing refused, nothing crashes. The colours are only
checked on a real device.

What macOS 27 does for such a window, read from its calls and code, in case it stays black on the tablet:

1. SkyLight opens the accelerator with type 0x20 in the program's own process, gives the surface its number (method 7) and its size (9). WindowServer has no part in it.
2. The renderer binds a drawable to that number: the plug-in asks for the size (broker method 20) and hands in two IOSurfaces (21).
3. At every flush AppKit draws the finished picture, in a second OpenGL context, into a surface of its own and queues that for Core Animation. The renderer finds
   the picture by the window's number in user space; the kernel is not asked. The surface lock calls (0, 1, 3, 4) are not used on this way.

MiaM1ku's v0.2.5 (0a96f51) adds the same parts for its older plug-in. There was nothing in it that ours lacks.

## Slow, but should work

- Geometry and tessellation shaders, transform feedback, `textureQueryLod`, line stipple: the renderer does these on the processors. Our shader compiler lacks vertex input for
  compute shaders. It has the LOD query since nm213/0063, for pixel shaders.
- Quads (OpenGL 2.1): Metal has none, so a small compute job writes their corners as triangles, on every GPU.

## The driver of 30 December, in the rig

- `gl-wide`: 41 of 41, as before.
- `answers` (new) compares what Apple's renderer calls with what our objects answer. Of 359 methods 7 are missing. Each of them is only reached on the way for Apple's own chips, or
  after the renderer has asked whether it is there.
- `setSamplePositions:count:` and `setPointSize:` still do nothing. The renderer called neither in any of our checks: the size of a point comes from the shader.

## Which abilities the renderer believes we have (patch 0066)

Apple's renderer never asks a device what it can do. `GLDDeviceRec::initWithDisplayMask` compares two names and takes a fixed table:

| the device says | table | what it means for us |
|---|---|---|
| maker "NVIDIA" (ours until 30 December) | 0x140 | the chip cannot choose the corner that colours a flat triangle |
| maker "AMD" and class `BronzeMtlDevice` (ours now) | 0x34d | it can; it draws triangles as points and takes OpenGL's depth range |
| one of Apple's families | 0x10000cdf | also needs `supportsFamily:` to say so, which would be untrue for every other program |
| anything else | - | the renderer stops |

OpenGL gives a flat triangle the colour of its last corner, Metal of its first. Under the NVIDIA table the renderer therefore wrote the corners of **every draw, flat or not**, in
another order with a compute job of its own. Under the other one it says `setProvokingVertexMode:` and the chip does it. In the rig, 500 draws of 1200 corners in a frame:

| draw | NVIDIA's table | now |
|---|---|---|
| triangles | 2.68 us and a job | 1.40 us |
| by index | 2.84 us and a job | 1.37 us |
| points | 2.77 us and a job | 1.36 us |
| quads | 2.68 us and a job | 2.62 us and a job |

That is the processor's part. On the tablet the chip saves the jobs as well.

The new table asks for more, and three things were wrong or missing in our driver:

- **The depth range comes in another form**: `near` is the middle and `far` the far end, for Metal's own `near + z * (far - near)` with z from -1 to 1. Our viewport did OpenGL's sum
  once more, half the range was lost. The renderer's quads that clear a part of the depth carry the depth itself and need the same sum. Under the old table they were
  already wrong: a clear of a part to 0.125 wrote 0.5625.
- **Sample masks and coverage** stand in the description of the pipeline (`sampleMask`, `sampleCoverage`, `sampleCoverageInvert`) and were never read. With coverage switched off the
  renderer sends 1.0 and leaves "inverted" as it was: it only counts below 1. Apple's own GPUs pass over "inverted" altogether.
- **The width of lines** was ignored.

One thing got worse: OpenGL 2.1 programs that fill front and back in different ways (`glPolygonMode` for one side only) get the back's way for both. 3.2 and later cannot ask for that.

`NM_V2_GL_TABLE=nvidia` in a program's environment brings the old table back, to compare. The checks: `rig.sh check` reads the state of every draw out of the chip's commands,
`a8xx_perf_rules_test raster` tests the commands alone, `baldur-gl-test` has `flat`, `points`, `samples`, `sides`, `lines` and `range` for the tablet. All 18 of its drawing checks are right
on this Mac's GPU and on Apple's software renderer.

## Minecraft on another port for this tablet

PiPiGaui's records R168b and R169 (27 December) name five causes for its drifting mouse, frozen pictures and flicker. Checked here one by one:

| their cause | here |
|---|---|
| the pointer's layer waits until the whole graphics chip is idle | the pointer is part of the desktop's picture, no such wait |
| the display driver sleeps 1 to 2 pictures for every move of the pointer | the same: no layer of its own |
| USB is asked in steps of 4 and 20 ms | to be measured with a mouse (item 112) |
| 5 to 11 jobs of the game stand in front of the desktop's | **possible here, more than there: nothing limited them.** Patch nm213/0067, `nm-queue-limit=1` |
| an OpenGL window reports its picture before the chip has drawn it; no wait before the depth cache changes | nothing in macOS 27.3 calls that method (`signalSharedEvent:`, looked for in the whole system library); the wait is there, both ways |

## First run on the tablet

1. With `baldur-gl=1` and a lab run. The kernel says `iceland-gpu: OpenGL through Metal, AppleMetalOpenGLRenderer (baldur-gl=1)`.
2. `opengl.txt`: the last line should be `verdict: OpenGL works ON THE GPU`. "ON THE PROCESSORS" with `registry` showing the name: CGL did not find the accelerator, or the renderer refused our device.
3. windowserver-sample.txt: no GLEngine and no AppleMetalOpenGLRenderer.
4. crashes.tar.gz: nothing new from Safari, Chess, Photos, Photo Booth. In the log: `GLDRendererMetal command buffer completion error`, `AIR compile failed`, GPU recoveries.
5. `opengl-window.txt`: the last line should be `verdict: windows work`; a frame with a wrong corner says which one and which way.
6. The report adds up to 20 s to the collection (normally about 2): `baldur-lab-collect` must leave room.

By hand: `/private/var/ngpu/bin/baldur-gl-test` in a Terminal, `--software` for comparison.

## Not verified

- Real games.
- Whether the sandbox lets sandboxed OpenGL programs open the accelerator (`iceland-gpu-clients`).
