# Records of the shader reader

`test.py`, `modules.py`, `reader.cpp` and `stages.metal` are juniorWee's (juniorWee/y700-gen5-macos, commit 4bce9d2, `experiments/air-records`, MIT), unchanged.
They compare old stores with typed pointers with new ones, and check that debug records change nothing. Their `--apple` needs Xcode's Metal toolchain.

`debugging.m` is ours and needs no toolchain: Metal compiles `stages.metal` while the program runs, with `debuggingEnabled`. It draws up the three pipelines, runs
the kernel and checks its numbers, on the Mac or on the tablet. `debugging IN.metal OUT.metallib [plain]` also writes the library, for `reader`.

`run.sh TREE` does all of this on the Mac; `tools/test-nm.sh` calls it.
