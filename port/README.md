# The port

Kernel patches, drivers and the build. It started as [juniorWee/y700-gen5-macos](https://github.com/juniorWee/y700-gen5-macos), and its history up to 25 December 2026 is in this repo's log.

| Folder | What it is |
|---|---|
| `src/UniXNU-baldur/` | The board for UniXNU: `board.toml`, drivers in `package/`, patches for the kernel in `patches/` |
| `patches/nm213/` | Patches for NativeMetal, the Metal driver |
| `docs/` | One page per driver: what it does, how it was measured, what went wrong |
| `tools/` | Sources, build, checks, reading logs |
| `experiments/` | Small programs that answered one question each |

Building starts with [docs/from-zero.md](docs/from-zero.md). The host tests need no tablet:

```bash
cd src/UniXNU-baldur && bash scripts/run-host-tests.sh
```
