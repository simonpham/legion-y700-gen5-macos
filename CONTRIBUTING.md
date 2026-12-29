# 🤝 Contributing

Hi 👋 and thanks!

**Found a bug?** Tell me the tablet's firmware, what you did, and what happened. The kernel's log helps most: `bash port/tools/pull-log.sh 1`. Remove your serial number, addresses and network names from it first.

**Have a fix?** Send a pull request:

- One thing per pull request.
- Say what caused the bug and how you know.
- Add a test that fails without the fix. Most drivers have one that runs on a Mac without a tablet: `cd port/src/UniXNU-baldur && bash scripts/run-host-tests.sh`.
- Something risky goes behind a boot word, off by default.
- Took code from somewhere? Name it in the folder's `UPSTREAM` file and in [THIRD_PARTY.md](THIRD_PARTY.md).

**Never send** firmware, Apple's files, finished images, keys or serial numbers.

Fixes to code that came from [juniorWee's port](https://github.com/juniorWee/y700-gen5-macos) are welcome there too.
