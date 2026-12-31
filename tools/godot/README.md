# The official Godot 3D demos as a test

Real programs with many effects, whose pictures can be compared: Godot's movie writer draws with a fixed clock, so picture number 60 is the same picture on every machine.

1. A folder `GODOT_DIR` with `app/Godot.app` (the official build for arm64) and `demos/3d_NAME/…` (godot-demo-projects, one release archive for each demo).
2. Once for each demo: `Godot.app/Contents/MacOS/Godot --headless --path DEMO --import`.
3. This Mac's pictures: `bash shots.sh $GODOT_DIR $GODOT_DIR/shots/mac 60 $(ls $GODOT_DIR/demos)`.
4. `clang -fobjc-arc -framework AppKit cmppic.m -o $GODOT_DIR/cmppic`; copy `app`, `demos` and the scripts to `~/.y700/games/godot` on the tablet.
5. `round.sh NAME DEMO...` draws, fetches, compares. `again.sh` finds pictures that are wrong now and then. `cool.sh` beside `many.sh` stops the demos while the battery is warm.

31 December 2026, driver with patches up to 0089: 29 of 30 demos as on an M1 Pro (at most 0.26 % of the pixels differ by more than 8 of 255). `3d_particles` throws at random on the Mac, too;
`3d_squash_the_creeps` has no picture from the Mac.
With patches up to 0093 the same 29. `3d_volumetric_fog` changed a little (mean 0.32 to 0.53): its noise is `fract(sin(p) * 43758.5)`, where one step in the last digit of `p` gives another
random number; no two kinds of chips agree there.
