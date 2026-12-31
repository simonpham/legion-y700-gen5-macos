# baldur-wifi: Wi-Fi (WCN7860 "Peach", 17cb:110e) for macOS on the Y700 Gen 5

**On the tablet level 4 (firmware and one scan) works** since 2026-12-22: link gen 3 x2 after 13 ms, the radio ready after 1.3 s, 39 networks (16 at 2.4 GHz,
23 at 5 GHz), no SMMU fault. The chip reports board id 0xff, so the default `bdwlan.elf` is right. Level 2 shows the networks in macOS's own
menu and ran ten minutes with 31 scans and no error. In the next boot it joined a network with a password from that menu and went online. The rest is comparison with
`hwinfo/live.dts`, Android's sysfs and Linux on this tablet.

`package/BaldurWifi` + `scripts/build-baldur-wifi.py` -> `libBaldurWifi.a`: rails and PCIe 0 link, memory and SMMU entry, the Ath12kWifi core
(Linux ath12k/mac80211/cfg80211 on a shim, compiled from source), en0 as a Wi-Fi interface, and the firmware. Origins and licences: `UPSTREAM`
in the package. mac80211, cfg80211, MHI and QRTR are GPL-2.0: a kernel with this archive is for private use only.

## Boot arguments

| argument | effect |
|---|---|
| `baldur-wifi` | 0/absent: nothing. 1: look (registers, PMIC, SMMU, memory attribute); chip stays off. 3: chip on, link, SMMU entry, stop. 4: firmware and one scan, no en0. 2: everything |
| `log-wifi=1` | the core's debug lines, four times the log budget |
| `wifi-hw-csum=1` | checksums by the radio (default: by macOS) |
| `wcn-hv=1` | upstream's higher rail voltages |
| `en0=0` | no en0 at all, neither ours nor the plain one |
| `baldur-awdl` | 0/absent: no awdl0, the radio core never hears of AWDL. 1: awdl0 for AirDrop (needs `baldur-wifi=2`). Other values: as 0 |
| `baldur-awdl-xfer` | 0/absent: as it is. 1 or 2: a faster AirDrop transfer at the station's cost (`core/0003`): while a peer connection is active, 48 or 32 ms at home between visits instead of 96, visits of at least 48 or 64 ms instead of 36, 6 or 8 frames in flight instead of 3. Written on 2026-12-24 after the owner found receiving slow; not measured yet (day97 carries `=2`) |
| `baldur-wifi-ps` | 0/absent: the radio never sleeps while joined, as it was. 1 (the board's setting): it may sleep between the access point's beacons while no display is lit. 2: always. At run time, by the logged-in user: `sysctl debug.baldur_wifi_ps=2` |
| `baldur-wifi-link` | how deep the PCIe link to the radio may sleep between two packets: 0 never, 1 lightly (L0s, L1), 2 deeply (L1.2), absent: 2. At run time `debug.baldur_wifi_link`. Awake it takes a quarter of a watt with the screen dark. L1.2 only when the chip can wait 228 us, as Android has it on this tablet (before 28 December: 86 us) |
| `baldur-wifi-sleep` | what the radio is told when the whole tablet sleeps: 0/absent nothing, it goes on by itself; 1 that nobody will answer: it stays joined with its own keep-alive every 30 s, its interrupts go off and the protocol on its link goes to M3 (`core/0023`). Nothing is torn down, no firmware is loaded again. On the tablet (30 December) the firmware refuses: ten times "busy", undone, Wi-Fi goes on. 2 the radio goes off: macOS loses the network, the firmware stops (`core/0024`, Linux's suspend of a radio nobody uses), then link, chip, clocks and the vote for the way to the memory (`SN4`) go, in the order of `LinkOff.h`; the power domains stay on. Afterwards all of it comes back, the firmware is loaded anew and macOS joins by itself. At run time `debug.baldur_wifi_sleep` |

**Power save** (`core/0004`, `ath12k/0014`). Linux's default for it is not compiled in and nothing asked for it, so the chip was never told. With the switch the
wish takes nl80211's way: cfg80211 keeps it over a new join and the radio's off and on, mac80211 passes it on once the station is joined, and the firmware sleeps
after a beacon interval without packets. In the log: `macOS asks for power save mode N`, `wifi: power save on: 0`, and from the chip's driver `vdev N power save
on`. Used here in the dark since 2026-12-28, within the 689 mW measured there; alone it was not measured. Another owner of this tablet saw 1.7 W less at rest with a different driver. Watch for Wi-Fi that looks joined but is dead after
about an hour (yzddmr6 #823: the access point's new WPA3 group key; power save is a suspect there). Test: `BaldurWifi/tests/core_runtime.py`.

Order for a first test: 1, 3, 4, 2. The start function returns at once; a line `next: ...` is flushed to storage before each step that can hang.
| `baldur-wifi-mhz` | For tests: joins only access points on this frequency, for example 5240 |
| `baldur-wifi-debug` | For tests: the core's debug mask (0x212: commands, joins, rules). The log then holds the network's name and addresses |

## Joined, but nothing comes in

Tests 32, 33 and 36 joined the access point at 5240 MHz, sent requests for an address, received not one packet and lost the link after about 12 s
(reason 4). The one at 5805 MHz, of the same network, always worked. ath12k writes the power limit that an access point announces (Power Constraint,
Country) for the whole radio, and the WCN7860 hears nothing after that. `ath12k/0012` gives the limit to the link, as the vendor driver does; it follows
denialwm/linux-perpetua pull request 252, which describes exactly this on a OnePlus 15. `ath12k/0013` takes away the firmware's leave to put both radios
into the 5 GHz band on its own (that project's pull request 264, first in yzddmr6/linux-sm8750-erhai), as Android does here with `enable_sbs=0`.

Verified in test 39 (`baldur-wifi-mhz=5240`): joined 2.8 s after the driver's start, limit 20 dBm asked for by the access point, first packets 0.1 s later, address
at the first request, no loss of the link in 5 minutes. Test 40 joined it again without that argument.

Whatever the cause: an access point that has not sent a single packet 5 s after the join is left for another one of the same network, and is not chosen
again for 10 minutes.

## Kernel patch (required)

`package/BaldurWifi/kernel-patches/0114-baldur-wifi-dma-normal-nc.patch`, after 0113. The radio's memory is 0xb0000000 + 128 MiB, low DDR that is
neither reserved in the device tree nor used by another of our drivers. XNU would map it as device memory, on which the core's copies fault.
The driver reads the attribute back and stops before it powers the chip when the patch is missing.

## Differences to iceland (OnePlus Pad 3 Pro)

| what | iceland | here | where |
|---|---|---|---|
| chip rails | 6 | 7: L3K_E1 1200 mV added | `qcom,cnss-peach` vdd-wlan-ant-share |
| S1J, S2J / S7F / S8F | 1000 / 1340 / 1960 mV | 892 / 1328 / 1876 mV, Android's vote (`wcn-hv=1`: upstream's) | vdd-wlan-*-config |
| Bluetooth antenna rail | - | L6K_E1 1800 mV | `wcn786x` qcom,bt-ant-ldo |
| pmk8850 gpio3 | sleep clock, written | thermistor input, never written | `lcm_therm` |
| PCIe bus vote | QPC0 | SN4 | interconnect of pcie@1c00000 |
| RPMh slot | 0 | 2 | rsc@18900000 qcom,tcs-config |
| BT_EN before Wi-Fi's power-up | untouched | low once, unless Bluetooth used it | Linux on this tablet |
| PARF interrupt mask 0x22c | not set | bits 23-30 on | SPI 141 "msi0" |
| SMMU | Gunyah bypass | free entry with UFS's one-to-one context | iommu-map 0x1400, 0x1401 |
| firmware | files of the OnePlus | this tablet's own | below |

Unchanged and compared: pins 16, 18, 19, 102, 103, 104, 204, 205; GCC votes, domains, resets; the 189-entry PHY table; the BDF table; BAR window.
Not voted: CX at nominal, which Linux asks for at Gen 3 (it is up for other blocks).

Link-descriptor cookies: this core never uses a cookie as an index (it reads only its bank bits and finds the descriptor by physical address), so
the paged cookies that crashed the Gen 4 driver do not apply; ring values used as an index are range checked by `ath12k/0010`.

## Firmware

From the tablet's `/vendor/firmware_mnt/image/peach` into `local/wifi-fw/` (private, mode 600): `amss20.bin`, `phy_ucode20.elf`, `aux_ucode20.elf`,
`bdwlan.elf`, `regdb.bin`, `qdss_trace_config_v2.cfg`, 7.9 MB. The build links them into the kernel (`BALDUR_WIFI_FW_DIR` for another folder), so
the radio works before login and without a volume.

The board file is a guess: 72 variants exist and the board id is not in any log. `bdwlan.elf` is the default one. The log line with `board_id`
decides: if a variant `local/wifi-fw/bdwlan/bdwlan.*` has that id, copy it over `local/wifi-fw/bdwlan.elf` and build again.

## User space: choosing a network

Networks are chosen in **macOS's own Wi-Fi menu or System Settings**. airportd talks to en0 (a user client, else ioctls); the driver passes the
join to `unixnu-wpa_supplicant`, a root daemon that does the WPA handshake. **Without the daemon there are no scans and no joins.**

**Reading the list of networks.** macOS asks for one network at a time until EIO, and airportd does so on several threads at once. Each has a place of its own in the list
(`ScanReaders.h`); with one for all, two readers each got a part of the networks. Test: `tests/scan_list.cpp`.

- Build: `build-baldur-wifi.py OUT macos27` (arm64e, signed ad hoc, 4 KiB pages). It has the shape of `[payload.runtime] wifi_tool`.
- Places: `/private/var/ngpu/bin/unixnu-wpa_supplicant`, `/private/var/ngpu/etc/wifi/wpa_supplicant.conf` (no network in it),
  `/Library/LaunchDaemons/org.unixnu.wifi.supplicant.plist`. Its CDHash must be in our trust bundle; the runtime builder does that by itself.
- Password: typed by the user on the tablet, once, into the Wi-Fi window; macOS keeps it in its keychain. Nothing of ours stores or logs it.
  Easiest with a USB keyboard. Without one: the on-screen keyboard (Y700 menu), one key at a time. On the Gen 4 that keyboard hit wrong keys
  while the picture was rotated in software (its PITFALLS 15): use portrait, or test it in TextEdit first. "Show password" helps.
- Kinds of network: open and WPA2 personal (8 to 63 characters), WPA3 personal is compiled in but untried. No company login (802.1X).
- `baldur-lab=280` restarts the tablet after 280 s, which is too short to type a password: raise it or drop it for level 2.

en0 exists from early boot, long before the radio; until then it answers as switched on and busy. The first "power off" airportd sends at
start-up is ignored once, because this macOS never had a radio and may have "off" stored. A later "off" by the user works.

**After a restart** nothing of ours reconnects, and nothing has to: airportd joins known networks by itself. In lab24 it stored the password in the
system keychain and read it back without an error; no log shows a restart after that yet. The Y700-5th-Gen port needed a password file because its
own daemon read the keychain (-25293); ours never asks for a password there.

## AirDrop (awdl0)

`BaldurWifiAwdl.cpp` (requests, packets), `BaldurWifiAwdlEther.cpp` (the interface), `WifiAwdlCore.h` (sheng's request layouts). The protocol is the
core's `nw_awdl_*.c`: a second device in the firmware (P2P device) that visits channels 6, 44 and 149 with remain-on-channel, a few milliseconds at
a time. The core does nothing for it until macOS switches AWDL on.

- **Joined network first** (`core/0001`): while AWDL only looks around, visits are at least 0.96 s apart when en0 has traffic, 8 s during a download.
  During a transfer (six seconds after the last packet of a connection) 96 ms. Expect a slower network during a transfer, not otherwise.
- **A device is gone when it was silent while the radio listened** (`core/0006`): the core forgot a device 5 s after its last announcement. Beside a network in use that is
  five visits of 36 ms, so devices went and came back 20 to 25 times per run (m3-log6, 7 and 9), and with the last one the visits lost the others' timing. Now 600 ms of
  listening have to pass, 30 s at most: about 14 s beside a busy network, 5 s where the radio listens often. Not yet run on the tablet.
- **Every announced slot is kept while AirDrop is in use** (`core/0010`, on; `sudo sysctl debug.baldur_awdl_slots=0` turns it off). The tablet announces that it listens in slots
  0, 2 and 10 of 16. Beside a network in use it kept 16 to 19 % of that time (one visit of 36 ms a second), so most of what a device sent was lost: slow to find, slow to send.
  With the switch it keeps 99 to 100 % on the simulated radio (`tests/core_runtime.py`), while AirDrop has services on the air; the network has the other 13 slots.
  The log says `AirDrop is in use: every announced slot is kept`. The difference to a Mac was named by the author's comparison with owl and OpenDrop. On the tablet (29 December) it costs the network nothing while AirDrop is not in
  use: 212 to 231 Mbit/s from the tablet and 230 to 287 to it, with 129 to 206 and 265 to 291 before.
- **Lost packets sent again** (`core/0005`, off): `sudo sysctl debug.baldur_awdl_resend=1`, `=0` back. A packet still waiting when a visit to AirDrop's channel ends comes back
  unsent; until now only macOS's TCP repeated it, much later. m3-log7: of 624 packets 198 arrived, 287 came back unsent, 139 had no answer. With the switch they go out at
  the next visit, in their order, 4 tries and 700 ms at most. It stays off: with the causes below fixed, transfers are as fast without it (29 December).
- **What the radio hears reaches the core** (`ath12k/0018`, by Miaoqing Pan of Qualcomm, linux-wireless, 9 May 2026): this chip writes the reports of its monitor filter with
  32-bit headers, the driver read them with 64-bit ones and got lost in almost every report. Before: 0 of 100 pings answered. After: 90 of 100.
- **Visits begin on time** (`core/0012`, `core/0014`, `ath12k/0017`, on): the firmware needs 11 ms to change the channel, and 78 to 113 ms when it has only just come home.
  `debug.baldur_awdl_early=1` asks that much sooner and stays over one empty slot instead of going home for it; `awdl_search=1` makes long visits while nobody is heard yet;
  `awdl_priority=1` gives the visits high priority. Linux works out a scan's priority and never puts it into the command, in its newest version too (ath11k as well).
- **The plan of the right country** (`core/0013`): the announced channels were those of another region.
- **Large packets** (`ath12k/0019`, `core/0016`, on): AirDrop's data went out at 6 Mbit/s, the firmware's choice when no rate is named: 2 ms on the air for 1540 bytes, once more
  for every try. Of pings from the tablet 45 of 48 came back with 100 to 700 bytes, 17 of 48 with 1400 (`tools/live/airdrop-sizes.sh` in the notes). `debug.baldur_awdl_rate`
  names the highest rate in Mbit/s, `debug.baldur_awdl_tries` the most tries.
- **The rate follows the distance** (`core/0018`): one fixed rate is slow for the device beside us or too fast for the one across the room. A device's data begins at 24 Mbit/s.
  Of 64 answers an eighth lost at most: a step faster, up to 54. More than a quarter lost, or a visit that begins without any answer: a step slower, down to 6. A faster step
  that fails is tried again after twice as many good answers each time. On the simulated radio 99 % arrive at every distance.
- **Several packets in one frame** (A-MSDU, IEEE 802.11 9.3.2.2). Every 802.11n device may send them; ours dropped such a frame as a whole and now takes it apart (`core/0022`).
  **Sending them does not work on this chip:** the firmware takes 1.8 ms for every frame we hand it, whatever its rate or length, so the tablet sends 3.8 Mbit/s, a third of the
  other direction, and two packets in one frame would have doubled that. But it does not send a frame of ours above some 1700 bytes: of pairs of echo requests 1684 bytes were
  answered, 1784 to 3088 never (`tools/live/airdrop-bundles.sh` in the notes), and one packet of a file has 1540. A transfer with them brought nothing or stood still. A Mac does take
  the short ones apart: of three packets in a frame of 324 to 1164 bytes 254 of 276 came back, 267 with single frames. The sending half was taken out again (it is in 554d3c9).
- **A packet's strength is its own** (`ath12k/0027`): it was that of the last packet the radio reported, anybody's. The Mac beside the tablet (-37 dBm) came in with -89 and -91, those of
  a neighbour's network. A leader is followed from -65 dBm on, so each such packet took the leadership away from the Mac, and our clock and plan of channels with it: 30 changes in 11.5 s,
  and in the transfers that found nothing the tablet hardly ever kept the Mac's clock. Strength and channel now come from the packet's own descriptor. `tests/monitor_memory.c`.
- **The leader may get 5 dB weaker before we leave it** (`core/0021`), as in OWL: at the border of -65 dBm it changed 488 times in 1000 announcements, now never. `tests/awdl_leader.c`.
- **The search goes on until somebody keeps the same clock** (`core/0019`): it ended as soon as anybody was heard. A neighbour's device at -89 dBm, too weak to be followed,
  was enough; the tablet went back to the slots of its own clock, which this Mac never shared, and nothing was found while the neighbour was in the air: 7 of 18 transfers in a
  row (m3-log67, `logs/live66/pairs2.txt`). On the simulated radio with such a neighbour: found after 0.8 s, 4 s at most; before 9.2 s, and some never.
- **A packet nobody answers does not end the search** (`core/0020`): any TCP packet of ours counted as a connection for 6 s. The last one of the transfer before, sent to a Mac that
  shared no slot with us any more, kept the tablet from searching while a neighbour's weak device was in the air. Now the other side must have sent or answered one. In the test:
  found after 1.0 s on average and 6.2 s at most, before 9.2 s and sometimes never in 30.
- **A connection keeps its slots** (`core/0017`): `awdl_slots` counted AirDrop as in use while it had services on the air, and during the transfer it may have none. Then each
  visit was one slot of 64 ms with 34 ms at home after it (m3-log65). Now a running connection counts too, up to seven neighbouring slots are one visit, and channel 6 is left out
  while it runs. On the simulated radio, a Mac's plan during a transfer: 98 % of its slots kept, 18 % before.
- **AirDrop cannot end Wi-Fi** (`core/0015`, `endLostSession` in `BaldurWifi.cpp`): the core tells the program that keeps en0 joined (the supplicant) of every AirDrop packet whose
  wait is over, all at once when a visit ends. 128 messages fill its queue; then the core gives its session up and en0 leaves the network, "by local choice". The program was
  never told, so Wi-Fi stayed away until the next start (m3-log62 and 63, seven seconds into a transfer). Now it hears only of en0, and a session that is given up is ended on
  its side too: launchd starts it anew. `debug.baldur_wifi_lose=1` tries that out: Wi-Fi was back after 2 s (29 December).
- **Line by line** (`core/0011`, `AwdlTrace.h`): `debug.baldur_awdl_trace=1`, then read `debug.baldur_awdl_log`: every visit, frame, packet and answer with its time and slot.
- **Aggregated frames** (`ath12k/0004`, `0011`): with AWDL on, the chip's monitor filter hands over frames that the core puts back into the normal path.
  Each subframe now keeps the addresses and the "more follow" mark of its frame. Without AWDL none of this code runs.
- **User space**: `vmm-hide=bluetoothd,BlueTool,wifip2pd,sharingd,rapportd`, because sharingd calls AirDrop "not ready" on a virtual machine.
  `airdrop-compat` (UniXNU's library in rapportd) is on by default.
- **Switching it on**: Finder > AirDrop, or Control Center > AirDrop, "Everyone". "Contacts Only" needs Apple certificates that this machine lacks.
- **No pairing codes** (`package/BaldurDesktop/tune.sh`): macOS 27 connects two devices that know them through the account's list of devices, which takes
  a Secure Enclave to join. Seen on the tablet on 29 December 2026 (macOS 27.3, a Mac beside it): the device was found on awdl0 after 11 s and dropped,
  "Dropping legacy endpoint since the device supports PIN pair, so it should be discovered over Rapport", and the share window stayed empty. The start-up
  script turns them off once (`PINPairingAirDrop` in `/Library/Preferences/com.apple.Sharing`); after that the tablet asks the device itself. To have
  them back: the same key with `true`, then restart. No need to sign out of the Apple Account.
- **The wake-up over Bluetooth works both ways** (same day): the Mac received the tablet's AirDrop advertisement byte for byte 10 ms after it started,
  the tablet the Mac's 35 times in 14 s.
- **Tests**: `package/BaldurWifi/tests/run.sh` (address, undefined-behaviour and thread checkers).

| log line | meaning |
|---|---|
| `wifi-awdl: awdl0 is there` | the interface exists |
| `awdl0 failed at: ...` | no AirDrop, Wi-Fi goes on |
| `wifip2pd opened awdl0's request channel` | macOS found it. Missing: wifip2pd does not run or does not see AWDL in the card's abilities |
| `AWDL on` | AirDrop asked for it. Missing with the AirDrop window open: `vmm-hide`, or Bluetooth off |
| `on, following, peers 1; announcements out .. in ..` | in stays 0: the chip delivers no AWDL frames (receive filter); out stays 0: remain-on-channel refused |
| `a peer is reachable, .. dBm -> 0` | macOS may connect. Another number: awdl0 has no route to it |
| `awdl: ua … ud=a/b/c/d` | our packets to one device since AirDrop started: arrived / came back unsent / no answer / other |
| `awdl: lost packets are …; so far refused=.. again=.. given up=..` | the visit ran out before the radio took it / queued again / lost for good |
| `packets out .. in ..` | in stays 0 with a reachable peer: data frames are lost; look at `lost` |

What is known about this chip's firmware, and what is not:

- The Pad 2 Pro's own WCN7860 driver runs AWDL beside a station with a second device (id 1), sends its data as WMI messages and warns that a second
  *peer* on a station device stops the firmware. We create no peer for AWDL. That driver uses a plain station device with channel switches, though;
  ours is a P2P device with remain-on-channel, seen working only on the WCN7850 with this same core.
- This tablet's firmware says at start `offchan_tx_wmi=0 offchan_data_tid=1` (m3-log23, m3-log24), so the core sends unicast data with the off-channel
  data command. It does send it (29 December: pings and transfers both ways).
- The receive filter that lets AWDL's address through is taken over from the QCC2072 layout (`ath12k/0004`); it works here.
- If the firmware stops because of any of this, Wi-Fi is gone until the next restart; then drop `baldur-awdl=1`.

## Compared with Linux, 29 December 2026

Our ath12k is the one of Linux 7.0.14. All 334 changes to it in Linux since December 2025 were held against this copy: 78 are in, 256 are not, and most of those are for Wi-Fi 8, other
chips, access points or tidying up. Taken over is what can happen on this tablet:

- **A packet over several receive buffers** (`ath12k/0020`, Linux 1e678e37ff): the chip describes the packet's end only in its last buffer, the driver read kind, checksums, decryption and
  errors from the first one, that is from old memory. Such a packet was lost. `tests/large_packet.c` changes every byte that must not count.
- **A restart is not a start** (`ath12k/0021`, Linux 07bef03ac1): when the router changes its channel width the interface starts again and was counted as one more. Every later question for
  statistics then waited 3 s with the driver's lock held. Linux saw packets in bursts only and a lost connection when the keys change.
- **MCS 15 only if this chip has it** (`ath12k/0022`, Linux 83d689bbe8): otherwise the firmware may choose a rate it cannot send, and nothing leaves for minutes. Wi-Fi 7 routers only.
- **AirDrop's receive path gives its buffers back** (`ath12k/0023`, Linux 1a10a55855, 4dfe8e3ac7, 97b144b82e, d8e8eac3fc): a packet with something wrong in it was given up with its buffers
  still taken. Linux frees them in one of the four ways out, here all four do. `tests/monitor_memory.c`: 200000 packets, half of them with a fault, no buffer forgotten or freed twice.
- **A report over several buffers** (`ath12k/0024`, after Linux 69b2d06daf): what its first buffer said was forgotten at the second.
- **The later packets of a bundle have a sender, too** (`ath12k/0025`, Linux 0e1308803d): the router may put several packets into one, and only the first one's buffer names the sender. For
  the others old memory was read; mac80211 drops a packet without a sender. Ordinary Wi-Fi, not only AirDrop. `tests/later_packets.c`: 125 of 1000 came through, now all.
- **Numbers from the firmware are checked before they are used** (`ath12k/0026`, six changes of Linux, named there). No test of its own: Linux's checks, unchanged.

`tests/linux_fixes_mac.c` runs the second and third in the real mac.c. Each test fails without its patch. None of these was seen in this tablet's logs: they are found by reading, not by
a fault. Worth a measurement one day: waking for every beacon that announces packets (af50baccaa; now every fifth, about half a second) and a shorter pause before packets are handed on
(6b31c3451b). Left out on purpose: a receive ring twice as large (15f7603b69, 10 MB more memory for up to 20 % more speed at full load).

## After a failure

The driver logs why, drops the SMMU entry and WLAN_EN and ends or parks its thread; en0 stays, without a link. The power domain, clocks and rails stay on until the
next restart. If the core stops on one of macOS's threads (not expected), that thread never returns and airportd hangs; the desktop goes on.

## Radio off

The core has one thread. A job that waits lets other work run inside its wait, and a job must never be cancelled from inside itself: the shim stops the core then
(`bug at lx_rt.c:249`), and Wi-Fi is gone until the next start. "Radio off" cancels four jobs of ath12k. One of them, which tells the firmware its channels, waited up to 20 s for a
country scan that patch 0009 had switched off but every disconnect still announced. So "off" soon after a disconnect stopped the core: at the restart in logs 18, 19, 23 and 24, where it
did no harm. Switching Wi-Fi off in the menu bar takes the same two steps; nobody had tried it on this tablet. Since 2026-12-28 the driver does not see the firmware's
offer of that scan at all (0009), and the job does not wait inside a real scan either, the end of the scan calls it again (0015). `tests/radio_off.py` runs ath12k's own functions through it.

The same stop had a second way in, at restarts of macOS (logs 23, 24, 31, 44): the supplicant goes, and its leaving closes the interface, which cancels the same jobs. On Linux
a program's request runs in the program's process, beside the driver's jobs. In the core it was a job itself, and the board's poll queued it inside every wait for the chip. With core/0009
requests are carried out by the radio's loop only, between the jobs; inside a wait only answers and events go out (`nw_wifi_control_send`). `tests/control_between.c` does both, with the real line of `nw_wifi_poll`.

## Shared WCN786x power sequencer (for Bluetooth, USB, video)

File `package/BaldurWifi/BaldurWcnPower.cpp` (from iceland's `package/power/IcelandWcnPower.cpp`), linked in
`libBaldurWifi.a`. The upstream names are kept, so upstream callers work unchanged. **Do not compile a second copy**
(duplicate symbols). Declarations: `package/BaldurWifi/BaldurWcnPower.h` (add `-I package/BaldurWifi`). Log prefix: `BALDUR Wcn:`.
A kernel with Bluetooth needs `build-baldur-wifi.py` in its archive list even when Wi-Fi stays off (`baldur-wifi` absent): our kernel link
refuses an undefined `weak_import`, so the only alternative is a weak hidden stand-in as in `BaldurDriverDefaults.c`.

```c
extern "C" {
/* radio: 0 = WLAN, 1 = Bluetooth. Turns the chip's shared rails, its RF clock and the PCIe NoC vote on, once; later
 * calls return at once. radio 1 additionally votes the Bluetooth antenna LDO L6K_E1 (1800 mV, wcn786x qcom,bt-ant-ldo)
 * and pulses BT_EN: low 100 ms, high, 100 ms, unless this driver has already set it high.
 * 0 = ok, -5 = a vote was refused or timed out, -12 = mapping or memory, else the errors of iceland_wcn_bt_reset
 * (for radio 1 a BT_EN failure is reported too; upstream hid it; BT_EN is not touched when a chip rail failed). A failed
 * call may be repeated. */
int  iceland_wcn_power_get(unsigned radio);
/* BT_EN = pmh0104@9 (SPMI bus 1) gpio5. 0 ok, -12 mapping failed, -13 pin not found / not owned by the application
 * processor, -14 the identity check of the PMIC block failed (nothing was written), -5 the PMIC refused a write,
 * -110 PMIC bus timeout. */
int  iceland_wcn_bt_reset(bool high);
/* Read-only dump of the rails and of BT_EN to the log. */
void iceland_wcn_power_dump(const char *tag);

int  iceland_pcie0_phy_power_get(void);              /* L3I_E0, L1D_E0: Wi-Fi's PCIe PHY only */
int  iceland_usb_power_get(void);                    /* USB PHY / repeater rails, once */
int  iceland_eusb2_repeater_mode(bool host);         /* only votes the USB rails here, see below */
int  iceland_video_rpmh_vote(uint32_t *foundMask);   /* mmcx/mxc nominal, MM0/MM1/SH1/CN0 */
int  iceland_video_rpmh_unvote(void);
}
```

Rules for callers

- Thread context only: the functions take a mutex and sleep (up to about 0.4 s). Never from an interrupt or a timer.
- Nothing powers the rails down again. Wi-Fi and Bluetooth each only drop their own enable pin (WLAN_EN = TLMM gpio16,
  BT_EN = PMIC gpio5), as Android does on this chip.
- **BT_EN belongs to Bluetooth.** Wi-Fi drives it low once before its first power-up (what Linux does on this tablet: the
  PMIC pin keeps its level over a warm reboot), and only if Bluetooth has not used it: after the first
  `iceland_wcn_bt_reset()` or `iceland_wcn_power_get(1)` Wi-Fi never touches BT_EN again. So the start order of the two
  drivers does not matter.
- WLAN_EN, SW_CTRL (TLMM gpio18, function `wcn_sw_ctrl`) and WLAN_SW (gpio19) are set up by Wi-Fi. Bluetooth may read
  gpio18 but must not write it.
- RPMh: this file uses **TCS 2** of the application processor's RSC (upstream: TCS 0), with its own mutex. Our device tree
  has three active slots (0 to 2). Drivers that bring their own RPMh code from iceland use TCS 0, so they do not collide
  with this file, but they do collide with each other: they need one common lock or different slots.
- That slot is polled with its interrupt masked, so nothing here needs the RSC's interrupt line (SPI 5). The mask register is shared by
  all slots and is changed read-modify-write without a lock against other files.
- The bus vote for PCIe goes to SN4 (upstream: QPC0, which is not on the PCIe-to-memory path of this chip).
- `baldur_wifi_bluetooth_pin_low_once()` is Wi-Fi's own. Boot argument `wcn-hv=1`: upstream's higher rail voltages, still inside Android's limits.
- There is no exported `iceland_power_log`; every driver needs its own static logger.
- USB: on this board the USB PHY's repeater is an external NXP PTN3222 on I2C (`hsphy@88e3000 usb-repeater` ->
  `eusb2_repeater@4f`, bus `i2c@a94000`; Android binds `eusb2-repeater-nxp` to 5-004f). The PMIC repeater pmih010x@7 fd00 that
  upstream switches is not in the path, so `iceland_eusb2_repeater_mode()` writes nothing to it: the USB port has to program the NXP
  chip itself.
