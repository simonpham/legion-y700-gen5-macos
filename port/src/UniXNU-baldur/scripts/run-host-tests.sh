#!/bin/bash
# SPDX-License-Identifier: BSD-2-Clause-Patent
# Every package's host tests on this Mac: no tablet, no kernel.   scripts/run-host-tests.sh [PART OF A NAME]
# One line per test, the end of its output where it fails; exit code 1 if any did. All of it takes some ten minutes.
# Tests that need files of the tablet (local/, see tools/pull-firmware.sh) leave out that part and say so.
set -u
cd "$(dirname "$0")/.." || exit 1
only=${1:-}; lab=$PWD/../..; out=$(mktemp -d "${TMPDIR:-/tmp}/baldur-tests.XXXXXX"); trap 'rm -rf "$out"' EXIT
export TMPDIR=$out; bad=0; good=0; left=0
if [ -x "$lab/venv/bin/python3" ]; then PATH=$(cd "$lab" && pwd)/venv/bin:$PATH; fi          # tools/setup-sources.sh makes it; Apple's own Python is too old for some
python3 -c 'import tomllib' 2>/dev/null || { echo "Python 3.11 or newer is missing: run tools/setup-sources.sh, or brew install python@3.12"; exit 1; }
desk=package/BaldurDesktop; panel=package/BaldurGopDisplay
c="xcrun clang -Wall -Wextra -fsanitize=address,undefined"; cpp="xcrun clang++ -std=c++20 -O1 -Wall -Wextra -fsanitize=address,undefined"

result() {                                                      # NAME CODE SECONDS
    if [ "$2" = 0 ]; then good=$((good + 1)); printf 'ok      %-40s %3s s\n' "$1" "$3"
    else bad=$((bad + 1)); printf 'FAILED  %-40s\n' "$1"; tail -15 "$out/log" | cut -c1-220 | sed 's/^/        /'; fi
}
wanted() { case $1 in *"$only"*) return 0;; *) return 1;; esac; }
runner() {                                                      # PACKAGE: it has a run.sh of its own
    wanted "$1" || return 0
    local from=$SECONDS code again=; bash "package/$1/tests/run.sh" >"$out/log" 2>&1; code=$?
    if [ $code != 0 ]; then                                     # some keep time with the clock on the wall: a busy Mac can be late
        again=" (at the second try)"; bash "package/$1/tests/run.sh" >"$out/log" 2>&1; code=$?
    fi
    result "$1/run.sh$again" $code $((SECONDS - from))
}
one() {                                                         # NAME "COMPILER WITH FLAGS AND FILES" [ARGUMENTS]
    local name=$1 build=$2 from=$SECONDS code; shift 2
    wanted "$name" || return 0
    $build -o "$out/test" >"$out/log" 2>&1 && "$out/test" "$@" >>"$out/log" 2>&1; code=$?
    result "$name" $code $((SECONDS - from)); rm -rf "$out/test" "$out/test.dSYM"
}
skip() { wanted "$1" || return 0; left=$((left + 1)); printf 'left    %-40s %s\n' "$1" "$2"; }

for p in BaldurAudio BaldurBluetooth BaldurCamera BaldurDp BaldurHaptics BaldurLab BaldurSd BaldurSensors BaldurVideo; do runner $p; done
if [ -d "${BALDUR_ATH12K_DIR:-$lab/work/drivers/wifi/Ath12kWifi}" ]; then runner BaldurWifi; else skip BaldurWifi/run.sh "needs tools/setup-sources.sh"; fi

if [ -f "${BALDUR_UFS_DIR:-$lab/src/ShengUfs}/PinnedMap.h" ]; then
    if wanted ufs/run.sh; then from=$SECONDS; bash tests/ufs/run.sh >"$out/log" 2>&1; result ufs/run.sh $? $((SECONDS - from)); fi
else skip ufs/run.sh "needs tools/setup-sources.sh"; fi
if [ -f ../UniXNU/drivers/RamBlock/PersistOverlay.h ]; then
    one storemove "$cpp -O2 -I../UniXNU/drivers/RamBlock ../../tools/storemove/test.cpp"                    # with a real disk: tools/storemove/rehearse.py
    # The same programs as on the tablet and the script that uses them, on a pretended flash.
    for t in pinned new-disk; do if wanted $t; then from=$SECONDS; python3 -I ../../tools/$t-test.py >"$out/log" 2>&1; result $t $? $((SECONDS - from)); fi; done
else skip storemove "needs tools/setup-sources.sh"; fi
if wanted check-build; then from=$SECONDS; python3 -I ../../tools/check-build-test.py >"$out/log" 2>&1; result check-build $? $((SECONDS - from)); fi
one log_stall "$cpp tests/log_stall.cpp"
one panic_end "$c tests/panic_end.c"
one panic_record "$c tests/panic_record.c"
if [ -f ../UniXNU/drivers/AppleKeyStoreState/NativeKeyStorePassword.h ]; then
    for t in app_password securetoken; do
        if wanted $t; then from=$SECONDS; python3 -I ../../experiments/securetoken-tests/test_$t.py >"$out/log" 2>&1; result $t $? $((SECONDS - from)); fi
    done
else skip app_password "needs tools/setup-sources.sh"; fi
if wanted program_pages; then from=$SECONDS; python3 -I tests/program_pages.py >"$out/log" 2>&1; result program_pages $? $((SECONDS - from)); fi
if wanted pinned_extents; then from=$SECONDS; python3 -I tests/pinned_extents.py >"$out/log" 2>&1; result pinned_extents $? $((SECONDS - from)); fi
if wanted apple_places; then from=$SECONDS; python3 -I tests/apple_places.py >"$out/log" 2>&1; result apple_places $? $((SECONDS - from)); fi
if wanted shared_cache_peek; then
    from=$SECONDS; python3 -I tests/shared_cache_peek.py >"$out/log" 2>&1; result shared_cache_peek $? $((SECONDS - from))
fi
if [ -f ../UniXNU/drivers/ArmDTPlatform/ArmDTPlatform.cpp ]; then
    if wanted nvram_path; then from=$SECONDS; python3 -I tests/nvram_path.py >"$out/log" 2>&1; result nvram_path $? $((SECONDS - from)); fi
else skip nvram_path "needs tools/setup-sources.sh"; fi
one BaldurWifi/link_rest "$cpp package/BaldurWifi/tests/link_rest.cpp"
one BaldurWifi/endpoint_state "$cpp package/BaldurWifi/tests/endpoint_state.cpp"
one BaldurWifi/link_off "$cpp -Ipackage/BaldurQcom package/BaldurWifi/tests/link_off.cpp -x c++ package/BaldurQcom/ClockVotes.c"
one BaldurBacklight/backlight_host "$cpp package/BaldurBacklight/tests/backlight_host.cpp"
one BaldurClock/clock_host "$c package/BaldurClock/tests/clock_host.c"
for t in swap_kind panel_color panel_night panel_modes panel_rate panel_timing quiet_bar panel_pace panel_tiles panel_turn panel_sleep; do one BaldurGopDisplay/$t "$cpp -I$panel $panel/tests/$t.cpp"; done
one BaldurGopDisplay/panel_turn_ways "$cpp -I$panel/tests/stub $panel/tests/panel_turn_ways.cpp"
one BaldurGopDisplay/panel_scan "$cpp -O1 -Wno-bitwise-op-parentheses -Wno-missing-field-initializers -I$panel/tests/stub_scan -I$panel -Ipackage/BaldurQcom $panel/tests/panel_scan.cpp -x c++ package/BaldurQcom/QcomRpmh.c package/BaldurQcom/RpmhTurn.c package/BaldurQcom/PmicBus.c"
one BaldurGopDisplay/panel_hold "$cpp -DBALDUR_HOLD_API -I$panel/tests/stub_hold $panel/tests/panel_hold.cpp"
one BaldurGopDisplay/panel_hold_race "xcrun clang++ -std=c++20 -O2 -march=armv8.5-a -Wall -Wextra -DBALDUR_HOLD_API -I$panel/tests/stub_hold $panel/tests/panel_hold_race.cpp"
one BaldurQcom/plain_io "xcrun clang++ -std=c++20 -O2 -arch arm64 -Wall -Wextra package/BaldurQcom/tests/plain_io.cpp"    # it reads its own code: no sanitizer in it
if wanted BaldurQcom/plain_io_users; then from=$SECONDS; bash package/BaldurQcom/tests/plain_io_users.sh >"$out/log" 2>&1; result BaldurQcom/plain_io_users $? $((SECONDS - from)); fi
one BaldurIdle/sleep_requests "$cpp -Ipackage/BaldurIdle -Ipackage/BaldurQcom package/BaldurIdle/tests/sleep_requests.cpp -x c++ package/BaldurQcom/QcomRpmh.c"
one BaldurIdle/sleep_kept "$cpp package/BaldurIdle/tests/sleep_kept.cpp"
one BaldurIdle/last_clocks "$cpp -Ipackage/BaldurIdle package/BaldurIdle/tests/last_clocks.cpp"
one BaldurIdle/wake_probe "$cpp -Ipackage/BaldurIdle package/BaldurIdle/tests/wake_probe.cpp"
one BaldurIdle/sleep_steps "$cpp -Ipackage/BaldurIdle -Ipackage/BaldurQcom package/BaldurIdle/tests/sleep_steps.cpp -x c++ package/BaldurQcom/QcomRpmh.c"
one BaldurIdle/sleep_lists "$cpp -Ipackage/BaldurIdle -Ipackage/BaldurQcom package/BaldurIdle/tests/sleep_lists.cpp -x c++ package/BaldurQcom/QcomRpmh.c"
one BaldurIdle/sleep_daily "$cpp -Ipackage/BaldurIdle package/BaldurIdle/tests/sleep_daily.cpp"
one BaldurIdle/sleep_weight "$cpp -Ipackage/BaldurIdle package/BaldurIdle/tests/sleep_weight.cpp"
one BaldurIdle/wake_date "$cpp -Ipackage/BaldurIdle package/BaldurIdle/tests/wake_date.cpp"
one BaldurIdle/wakers "$cpp -pthread -Ipackage/BaldurIdle package/BaldurIdle/tests/wakers.cpp"
one BaldurIdle/overslept "$cpp -Ipackage/BaldurIdle package/BaldurIdle/tests/overslept.cpp"
one BaldurIdle/woke "$cpp -Ipackage/BaldurIdle package/BaldurIdle/tests/woke.cpp"
one BaldurIdle/chip_depth "$cpp -Ipackage/BaldurIdle -Ipackage/BaldurQcom package/BaldurIdle/tests/chip_depth.cpp -x c++ -Wno-missing-field-initializers package/BaldurQcom/QcomSmem.c"
one BaldurIdle/idle_policy "$cpp -Ipackage/BaldurIdle package/BaldurIdle/tests/idle_policy.cpp"
one BaldurIdle/wake_line "$cpp -Ipackage/BaldurIdle package/BaldurIdle/tests/wake_line.cpp"
if wanted BaldurIdle/sleep_wait; then
    from=$SECONDS; python3 -I package/BaldurIdle/tests/sleep_wait.py >"$out/log" 2>&1; result BaldurIdle/sleep_wait $? $((SECONDS - from))
fi
one BaldurPlatform/bells "$cpp package/BaldurPlatform/tests/bells.cpp"
one BaldurPlatform/secure_log "$cpp -Ipackage/BaldurPlatform package/BaldurPlatform/tests/secure_log.cpp"
one BaldurPlatform/last_words "$cpp -Ipackage/BaldurPlatform package/BaldurPlatform/tests/last_words.cpp"
one BaldurPlatform/away "$cpp package/BaldurPlatform/tests/away.cpp"
one BaldurPlatform/power_key "$cpp -Ipackage/BaldurPlatform package/BaldurPlatform/tests/power_key.cpp"
one BaldurPlatform/key_pair "$cpp -Ipackage/BaldurPlatform package/BaldurPlatform/tests/key_pair.cpp"
one BaldurPlatform/hang_restart "$cpp -Ipackage/BaldurPlatform package/BaldurPlatform/tests/hang_restart.cpp"
one BaldurPlatform/patience "$cpp -Ipackage/BaldurPlatform package/BaldurPlatform/tests/patience.cpp"
one BaldurPlatform/screen "$cpp -Ipackage/BaldurPlatform/tests/stub_screen -Ipackage/BaldurPlatform package/BaldurPlatform/tests/screen.cpp package/BaldurPlatform/BaldurScreen.cpp $panel/MacDisplayPower.cpp"
one BaldurPlatform/leaving "$cpp -Ipackage/BaldurPlatform/tests/stub_leaving -Ipackage/BaldurPlatform package/BaldurPlatform/tests/leaving.cpp"
one BaldurPlatform/empty "$cpp -Ipackage/BaldurPlatform package/BaldurPlatform/tests/empty.cpp"
one BaldurPlatform/charge_limit "$cpp -Ipackage/BaldurPlatform package/BaldurPlatform/tests/charge_limit.cpp"
one BaldurPlatform/charge_heat "$cpp -Ipackage/BaldurPlatform package/BaldurPlatform/tests/charge_heat.cpp"
one BaldurPlatform/warmth "$cpp -Ipackage/BaldurPlatform package/BaldurPlatform/tests/warmth.cpp"
one BaldurPlatform/on_battery "$cpp -Ipackage/BaldurPlatform package/BaldurPlatform/tests/on_battery.cpp"
one BaldurPlatform/power_meter "$cpp package/BaldurPlatform/tests/power_meter.cpp"
one BaldurPlatform/supply_voters "$cpp package/BaldurPlatform/tests/supply_voters.cpp"
one BaldurPlatform/typec_look "$cpp -DBALDUR_TYPEC_MODEL -Ipackage/BaldurPlatform package/BaldurPlatform/tests/typec_look.cpp"
one BaldurPlatform/goodbye "$c -std=gnu11 -Ipackage/BaldurQcom package/BaldurPlatform/tests/goodbye.c package/BaldurQcom/QcomGlink.c"
for t in heat_limit load_policy picture_chase memory_policy bandwidth_counter llcc_slices more_pages; do one BaldurPower/$t "$cpp -Ipackage/BaldurPower package/BaldurPower/tests/$t.cpp"; done
# baldur-more-memory's ranges and owners: the header that the kernel patch makes
sed -n '/^+++ b\/osfmk\/arm64\/baldur_more_memory.h/,/^--- /p' patches/xnu-12377/0135-baldur-more-memory.patch | sed -n 's/^+//p' | sed 1d >"$out/baldur_more_memory.h"
one BaldurPower/more_memory "$c -I$out package/BaldurPower/tests/more_memory.c"
one BaldurTouch/touch_latch "$cpp package/BaldurTouch/tests/touch_latch.cpp"
one BaldurTouch/touch_line "$cpp package/BaldurTouch/tests/touch_line.cpp"
one BaldurTouch/touch_charger "$cpp -Ipackage/BaldurTouch package/BaldurTouch/tests/touch_charger.cpp"
one BaldurTouch/touch_health "$cpp package/BaldurTouch/tests/touch_health.cpp"
firmware=$(ls "$lab"/local/touch-fw/*.bin 2>/dev/null | head -1)
if [ -n "$firmware" ]; then
    xcrun clang -c -Wall -Wextra package/BaldurTouch/BaldurNvtProtocol.c -o "$out/nvt.o" &&
        one BaldurTouch/touch_host "$cpp package/BaldurTouch/tests/touch_host.cpp $out/nvt.o" "$firmware"
else skip BaldurTouch/touch_host "needs local/touch-fw"; fi
one BaldurUsb/usb_model "$cpp -DBALDUR_USB_MODEL -Ipackage/BaldurUsb -Ipackage/BaldurQcom package/BaldurUsb/tests/usb_model.cpp"
for t in usb_gadget_host ncm_host usb_idle_host log_cursor_host; do
    one BaldurUsb/$t "$cpp -Ipackage/BaldurUsb/gadget package/BaldurUsb/gadget/tests/$t.cpp"
done
one BaldurUsb/usb_role_host "$cpp package/BaldurUsb/tests/usb_role_host.cpp"
if wanted BaldurUsb/turns; then
    from=$SECONDS; bash package/BaldurUsb/tests/turns.sh >"$out/log" 2>&1; result BaldurUsb/turns $? $((SECONDS - from))
fi
one BaldurQcom/shared_requests "$c -std=c11 -Ipackage/BaldurQcom package/BaldurQcom/tests/shared_requests.c package/BaldurQcom/RpmhTurn.c"
one BaldurQcom/scmi "$cpp -Ipackage/BaldurQcom package/BaldurQcom/tests/scmi.cpp"
one BaldurQcom/aop "$cpp -Ipackage/BaldurQcom package/BaldurQcom/tests/aop.cpp -x c++ -Wno-missing-field-initializers package/BaldurQcom/QcomAop.c package/BaldurQcom/QcomQmp.c"
one BaldurQcom/trail "$c -std=c11 -Ipackage/BaldurQcom package/BaldurQcom/tests/trail.c package/BaldurQcom/Trail.c"
one BaldurQcom/pmic_bus "$cpp -Ipackage/BaldurQcom package/BaldurQcom/tests/pmic_bus.cpp -x c++ package/BaldurQcom/PmicBus.c"
one BaldurQcom/clock_votes "$cpp -Ipackage/BaldurQcom package/BaldurQcom/tests/clock_votes.cpp -x c++ package/BaldurQcom/ClockVotes.c"
one BaldurQcom/pmic_pin "$cpp -Ipackage/BaldurQcom package/BaldurQcom/tests/pmic_pin.cpp"
one adreno840/hfi_tables "$cpp package/adreno840/tests/hfi_tables.cpp -x c++ package/adreno840/IcelandHfi.c"
one adreno840/gmu_start "$cpp package/adreno840/tests/gmu_start.cpp -x c++ package/adreno840/IcelandGmu.c"
one adreno840/gpu_kept "$cpp package/adreno840/tests/gpu_kept.cpp"
one adreno840/gpu_recover "$cpp package/adreno840/tests/gpu_recover.cpp"
one adreno840/gpu_clock "$cpp package/adreno840/tests/gpu_clock.cpp"
one adreno840/dark_rest "$cpp package/adreno840/tests/dark_rest.cpp"
one adreno840/gpu_turn_packets "$cpp package/adreno840/tests/gpu_turn_packets.cpp"
one adreno840/packed_picture "$cpp package/adreno840/tests/packed_picture.cpp"
one adreno840/gpu_use "$cpp package/adreno840/tests/gpu_use.cpp"
if wanted adreno840/gpu_programs; then
    from=$SECONDS; python3 -I package/adreno840/tests/gpu_programs.py >"$out/log" 2>&1; result adreno840/gpu_programs $? $((SECONDS - from))
fi
one adreno840/job_times "$cpp package/adreno840/tests/job_times.cpp"
one adreno840/gpu_hang_rule "$cpp package/adreno840/tests/gpu_hang_rule.cpp"
one adreno840/gpu_progress "$cpp package/adreno840/tests/gpu_progress.cpp"
one adreno840/surface_writes "$cpp package/adreno840/tests/surface_writes.cpp"
one adreno840/job_order "$cpp package/adreno840/tests/job_order.cpp"
one adreno840/job_order_wait "$cpp package/adreno840/tests/job_order_wait.cpp"
one adreno840/mirror_request "$cpp -Wno-multichar package/adreno840/tests/mirror_request.cpp"
one adreno840/mirror_line "xcrun clang++ -std=c++20 -O1 -Wall -Wextra -fsanitize=thread package/adreno840/tests/mirror_line.cpp"
for t in gpu_turn_driver gpu_copy_driver gpu_hang_driver gpu_program_pages; do
    wanted "adreno840/$t" || continue
    from=$SECONDS; code=0; bash package/adreno840/tests/driver.sh $t >"$out/log" 2>&1 || code=$?
    result "adreno840/$t" $code $((SECONDS - from))
done

for t in osk_focus osk_keys osk_room; do one BaldurDesktop/$t "$c -I$desk/osk $desk/tests/$t.c"; done
one BaldurDesktop/osk_pinyin "$c -fobjc-arc -I$desk/osk $desk/tests/osk_pinyin.m $desk/osk/BaldurPinyin.m -framework Foundation" "$(mktemp -d)"
for t in pace_stats gpu_times; do one BaldurDesktop/$t "$c -O1 $desk/tests/$t.c"; done
if wanted BaldurDesktop/watts; then
    from=$SECONDS; python3 -I $desk/tests/watts.py >"$out/log" 2>&1; result BaldurDesktop/watts $? $((SECONDS - from))
fi
one BaldurDesktop/panel_profile "$c -fobjc-arc -I$desk/menu $desk/tests/panel_profile.m -framework AppKit -framework ColorSync"
one BaldurDesktop/torch_switch "$c -I$desk/menu $desk/tests/torch_switch.c"
one BaldurDesktop/try_switches "$c -I$desk/menu $desk/tests/try_switches.c"
one BaldurDesktop/sleep_choice "$c -I$desk/menu $desk/tests/sleep_choice.c"
one BaldurDesktop/lid_rest "$c -I$desk/menu $desk/tests/lid_rest.c"
one BaldurDesktop/idle_rest "$c -I$desk/menu $desk/tests/idle_rest.c"
one BaldurMacos27Services/key_store_record "$cpp -Ipackage/BaldurMacos27Services/tests/stub package/BaldurMacos27Services/tests/key_store_record.cpp package/BaldurMacos27Services/AppleKeyStoreHooks.cpp"
for t in tune_airdrop tune_jobs tune_receipts tune_sample tune_spotlight; do
    wanted BaldurDesktop/$t || continue
    from=$SECONDS; bash $desk/tests/$t.sh >"$out/log" 2>&1; result BaldurDesktop/$t $? $((SECONDS - from))
done
if wanted BaldurPlatform/kernel_switches; then
    from=$SECONDS; bash package/BaldurPlatform/tests/kernel_switches.sh >"$out/log" 2>&1; result BaldurPlatform/kernel_switches $? $((SECONDS - from))
fi
runner BaldurTorch
one BaldurDesktop/rotate_follow "$c -I$desk/rotate $desk/tests/rotate_follow.c -framework CoreFoundation"
one BaldurDesktop/rotated_agent "$c -fobjc-arc -fblocks -I$desk $desk/tests/rotated_agent.m -framework Foundation -framework CoreGraphics -framework IOKit"
if wanted BaldurDesktop/pace_rehearsal; then
    from=$SECONDS; python3 -I $desk/tests/pace_rehearsal.py >"$out/log" 2>&1; result BaldurDesktop/pace_rehearsal $? $((SECONDS - from))
fi
skip BaldurDesktop/osk_look "draws pictures to look at, see its first lines"

echo "$good passed, $bad failed, $left left out"
[ $bad = 0 ]
