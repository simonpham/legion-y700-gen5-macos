#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Builds and runs the host tests of awdl0 (macOS on arm64). BALDUR_ATH12K_DIR: the Ath12kWifi checkout, for its nw_abi.h.
set -e
here=$(cd "$(dirname "$0")" && pwd)
module=${BALDUR_ATH12K_DIR:-$here/../../../../../work/drivers/wifi/Ath12kWifi}
out=${BALDUR_WIFI_TEST_OUT:-$(mktemp -d)}
fakes=$out/fakes
for h in IOKit/IOLib.h IOKit/IOLocks.h IOKit/IOMessage.h IOKit/IOService.h IOKit/IODeviceMemory.h IOKit/pwr_mgt/RootDomain.h net/if.h net/bpf.h \
         net/kpi_interface.h pexpert/pexpert.h sys/kauth.h sys/kern_event.h sys/kpi_mbuf.h sys/kernel_types.h sys/proc.h sys/systm.h; do
  mkdir -p "$fakes/$(dirname $h)"
  echo '#include "fake_kernel.h"' > "$fakes/$h"
done
flags="-O1 -g -Wall -Wextra -Werror -fno-omit-frame-pointer -I$here/.. -I$module/include"
memory="-fsanitize=address,undefined -fno-sanitize-recover=undefined"
c++ -std=c++17 $flags $memory "$here/awdl_requests_host.cpp" -o "$out/awdl_requests_host"
"$out/awdl_requests_host"
for kind in memory threads; do
  [ $kind = memory ] && sanitize=$memory || sanitize=-fsanitize=thread
  c++ -std=c++20 $flags $sanitize -I"$fakes" -I"$here" "$here/awdl_host.cpp" "$here/../BaldurWifiAwdl.cpp" -o "$out/awdl_host_$kind"
  echo "awdl_host, $kind:"
  "$out/awdl_host_$kind"
done
c++ -std=c++17 $flags $memory "$here/awdl_trace.cpp" -o "$out/awdl_trace"
"$out/awdl_trace"
# When macOS is told of a new list of networks: the driver's own lines.
mkdir -p "$out/scan"
sed -n '/^void onScanDone()/,/^void onJoinDone/p' "$here/../BaldurWifiNet.cpp" | sed '$d' > "$out/scan/reports.inc"
sed -n '/const bool merged = /,/baldur_wifi_wake();/p' "$here/../BaldurWifiNet.cpp" > "$out/scan/start.inc"
sed -n '/^    case kScanResult: {/,/^    }/p' "$here/../BaldurWifiNet.cpp" > "$out/scan/read.inc"
c++ -std=c++20 $flags $memory -I"$out/scan" "$here/scan_list.cpp" -o "$out/scan/scan_list"
"$out/scan/scan_list"
# A session the core has given up is over for the supplicant as well.
sed -n '/^bool endLostSession()/,/^}/p' "$here/../BaldurWifi.cpp" > "$out/scan/ended.inc"
c++ -std=c++20 $flags $memory -I"$out/scan" "$here/lost_session.cpp" -o "$out/scan/lost_session"
"$out/scan/lost_session"
# The supplicant's side of the control channel with our patches (userspace/), in a copy.
mkdir -p "$out/user" && cp -R "$module/userspace" "$out/user/"
grep -v '^#' "$here/../userspace/series" | while read -r name; do patch -s -p1 -d "$out/user" < "$here/../userspace/$name"; done
cc -std=gnu11 -O1 -g $memory -I"$module/include" -I"$out/user/userspace" -Dsend=refuse -c "$out/user/userspace/nw_control_client.c" -o "$out/user/client.o"
cc -std=gnu11 -O1 -g $memory -I"$module/include" -I"$out/user/userspace" "$here/dead_session.c" "$out/user/client.o" "$module/src/nw_control_wire.c" \
  -o "$out/user/dead_session"
"$out/user/dead_session"
# Every image is offered to a loader that had its pause and its contexts (core/0026).
mkdir -p "$out/again/src" && cp "$module/src/nw_mhi.c" "$out/again/src/"
patch -s -p1 -d "$out/again" < "$here/../core/0026-contexts-before-every-image.patch"
sed -n '/^void nw_mhi_pre_load/,/^}/p' "$out/again/src/nw_mhi.c" > "$out/again/pre_load.inc"
cc -std=gnu11 $flags $memory -I"$out/again" "$here/image_again.c" -o "$out/again/image_again"
"$out/again/image_again"
# The core's side of it: nw_control.c with our patches (core/0008, 0009) on the module's own runtime.
mkdir -p "$out/control" && cp -R "$module/src" "$out/control/"
mkdir -p "$out/control/shim" && cp -R "$module/shim/src" "$out/control/shim/"
grep -v '^#' "$here/../core/series" | while read -r name; do
  grep -Eq '^\+\+\+ b/(src/nw_control|shim/src/lx_rt).c' "$here/../core/$name" && patch -s -p1 -d "$out/control" < "$here/../core/$name" || true; done
if [ -d "$module/out/pinned" ]; then
  grep -B1 '^void nw_wifi_poll(void)' "$out/control/src/nw_wifi.c" > "$out/control/nw_wifi_poll.inc"
  # A work that cancels itself, or is cancelled by what it waits for (0025), and the worker goes on.
  cc -std=gnu11 -O1 -g -w $memory -I"$module/shim/include" -I"$module/include" -I"$module/out/pinned" "$here/running_work.c" "$out/control/shim/src/lx_rt.c" \
    "$module/src/nw_rfkill.c" "$module/src/nw_device.c" -o "$out/control/running_work"
  "$out/control/running_work"
  for name in control_retry control_between; do
    cc -std=gnu11 -O1 -g -w $memory -I"$out/control" -I"$module/shim/include" -I"$module/include" -I"$module/out/pinned" "$here/$name.c" "$out/control/src/nw_control.c" \
      "$module/src/nw_control_wire.c" "$out/control/shim/src/lx_rt.c" -o "$out/control/$name"
    "$out/control/$name"
  done
else echo "left out: running_work.c, control_retry.c and control_between.c need a build's $module/out"; fi
# The core with our patches (core/): Linux's cfg80211 and mac80211 on a simulated radio. They are staged by the first build.
if [ -d "$module/out/mac80211" ]; then mkdir -p "$out/core"; python3 -I "$here/core_runtime.py" "$module" "$out/core"
else echo "left out: core_runtime.py needs a build's $module/out"; fi
# The radio's rest in a sleep of the tablet (core/0023), or off (0024): the lines themselves, with a pretended firmware and link.
mkdir -p "$out/rest" && cp -R "$module/src" "$out/rest/"
grep -v '^#' "$here/../core/series" | while read -r name; do
  grep -q '^+++ b/src/nw_wifi.c' "$here/../core/$name" && patch -s -p1 -d "$out/rest" < "$here/../core/$name" || true; done
sed -n '/^enum { REST_AWAKE/,/^\/\* Returns nonzero while traffic moves/p' "$out/rest/src/nw_wifi.c" | sed '$d' > "$out/rest/rest.inc"
sed -n '/^int nw_wifi_step(void) {/,/== REST_ASLEEP.*) return 0;/p' "$out/rest/src/nw_wifi.c" | sed 1d > "$out/rest/rest_step.inc"
htc=$module/deps/linux/drivers/net/wireless/ath/ath12k
if [ -d "$htc" ]; then
  cp "$htc/htc.c" "$htc/htc.h" "$htc/core.h" "$out/rest/"
  patch -s -p1 -d "$out/rest" < "$here/../ath12k/0028-ath12k-reason-of-a-refused-rest.patch"
  sed -n '/struct completion wakeup_completed;/,/} wow;/p' "$out/rest/core.h" | sed '$d' > "$out/rest/wow_members.inc"
  { grep -E '^#define HTC_MSG_(MESSAGEID|NACK_SUSPEND_REASON)' "$out/rest/htc.h"; sed -n '/^enum ath12k_htc_msg_id {/,/^};/p' "$out/rest/htc.h"; } > "$out/rest/htc_names.inc"
  sed -n '/^static void ath12k_htc_suspend_complete/,/^}/p' "$out/rest/htc.c" > "$out/rest/htc_complete.inc"
  sed -n '/case ATH12K_HTC_MSG_SEND_SUSPEND_COMPLETE:/,/case ATH12K_HTC_MSG_WAKEUP/p' "$out/rest/htc.c" | sed '$d' > "$out/rest/htc_cases.inc"
  cc -std=gnu11 -O1 -g -Wall -Wextra -Werror $memory -I"$out/rest" "$here/radio_rest.c" -o "$out/rest/radio_rest"
  "$out/rest/radio_rest"
else echo "left out: radio_rest.c needs $module/deps"; fi
# ath12k with our patches (ath12k/), its real mac.c, reg.c and wmi.c, prepared in a copy.
if [ -d "$module/deps/linux" ]; then mkdir -p "$out/radio"; python3 -I "$here/radio_off.py" "$module" "$out/radio"
else echo "left out: radio_off.py needs $module/deps"; fi
echo "all host tests passed"
