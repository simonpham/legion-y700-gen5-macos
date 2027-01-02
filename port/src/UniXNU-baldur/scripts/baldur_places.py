#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
"""Where things of Apple's prelinked extensions stand in the kernel file of the macOS that is being built, looked up by name at build time. A number in a
source file belongs to one macOS build: on the next one the same place holds another function, and nothing tells until it runs."""
from __future__ import annotations

import sys
from pathlib import Path

from baldur_hid_abi import find_kernelcache

GRAPHICS, AV = "com.apple.iokit.IOMobileGraphicsFamily", "com.apple.iokit.IOAVFamily"
DISPLAY = {  # package/BaldurGopDisplay/GopDisplaySupport.cpp
    "kIoavTimingMetaClassFixture": (AV, "__ZN22IOAVVideoTimingElement10gMetaClassE"),
    "kIoavColorMetaClassFixture": (AV, "__ZN21IOAVVideoColorElement10gMetaClassE"),
    "kIoavTimingVtableFixture": (AV, "__ZTV22IOAVVideoTimingElement"),
    "kIoavColorVtableFixture": (AV, "__ZTV21IOAVVideoColorElement"),
    "kIoavColorFactoryFixture": (AV, "__ZN21IOAVVideoColorElement16withCapabilitiesE16IOAVStandardTypej22IOAVVideoPixelEncoding26IOAVVideoColorDynamicRange"
                                     "18IOAVVideoColorEOTF20IOAVVideoColorimetrybPK12OSDictionaryS7_S7_PK5OSSet"),
    "kLegacySwapNotifyDispatchFixture": (GRAPHICS, "__ZN25IOMobileFramebufferLegacy26swap_notify_dispatch_gatedEyyy"),
    "kLegacyRefreshPropertiesFixture": (GRAPHICS, "__ZN25IOMobileFramebufferLegacy27setDisplayRefreshPropertiesEv"),
    "kLegacySwapInfoDispatchFixture": (GRAPHICS, "__ZN25IOMobileFramebufferLegacy25swap_info_notify_dispatchEPNS_12SwapInfoBlobE"),
}
MONITOR = {"kHotPlugNotify": (GRAPHICS, "__ZN25IOMobileFramebufferLegacy14hotPlug_notifyEy")}  # package/BaldurDp/BaldurDpDisplay.cpp


def find_places(image_of, data: bytes, wanted: dict) -> dict:
    """{constant: address}; image_of is XnuPrelink's kc_image.Image."""
    whole, tables, places = image_of(data), {}, {}
    for constant, (kext, symbol) in wanted.items():
        if kext not in tables:
            if kext not in whole.entries:
                raise SystemExit(f"{kext} is not in the kernel file")
            tables[kext] = {}
            for address, names in image_of(data, whole.entries[kext][1]).symbols().items():
                for name in names:
                    tables[kext].setdefault(name, set()).add(address)
        found = tables[kext].get(symbol, set())
        if len(found) != 1:
            raise SystemExit(f"{kext} has {len(found)} places called {symbol}")
        places[constant] = found.pop()
    return places


def write_places(header: Path, framework: Path, device: Path, macos: dict, wanted: dict) -> None:
    data = find_kernelcache(framework, device, macos).read_bytes()
    sys.path.insert(0, str(framework / "kits/XnuPrelink"))
    import kc_image  # type: ignore

    places = find_places(kc_image.Image, data, wanted)
    header.write_text(f"/* Made by scripts/baldur_places.py from the kernel file of macOS {macos['build']}. */\n#pragma once\n#include <stdint.h>\n" +
                      "".join(f"constexpr uintptr_t {constant} = {address:#x}ull;  /* {wanted[constant][1]} */\n" for constant, address in places.items()))
