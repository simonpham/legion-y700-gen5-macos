#!/bin/bash
# build.sh: storemove for the tablet (aarch64, no libc). Needs Homebrew's llvm and lld, and src/UniXNU (tools/setup-sources.sh).
set -e; cd "$(dirname "$0")"
"$(brew --prefix llvm)/bin/clang++" --target=aarch64-linux-gnu -std=c++17 -fuse-ld=lld -nostdlib -static -ffreestanding -fno-stack-protector -fno-exceptions -fno-rtti \
  -fno-threadsafe-statics -Wall -Wextra -Wno-register -Wno-unused-const-variable -Wno-unused-function -O2 -Ibare -I../../src/UniXNU/drivers/RamBlock storemove.cpp -o storemove
ls -l storemove
