// SPDX-License-Identifier: BSD-2-Clause-Patent
// What is built but not proven on a tablet yet, to turn on and off by a tap (Y700.app, "Try Out") instead of `sudo sysctl` in Terminal, which is
// hard to type without a keyboard. Off after every start, but for what the boot line turns on (baldur-lid=2). What has proven itself becomes the default in its driver and leaves this list.
#pragma once
#include "KernelSwitch.h"

struct TrySwitch {
    const char *name;               // debug.NAME
    uint8_t off, on;
    const char *en, *zh;
};
static const struct TrySwitch kTrySwitches[] = {
    {"baldur_gpu_floors", 0, 1, "Lower Graphics Speed (cooler)", "降低图形频率（更凉）"},
    {"baldur_panel_rate", 1, 2, "Refresh a Still Screen Less Often (cooler)", "画面静止时降低刷新率（更凉）"},
    {"baldur_wifi_ps", 0, 2, "Let Wi-Fi Sleep When Idle", "Wi-Fi 空闲时休眠"},
    {"baldur_dp_direct", 0, 1, "Monitor: Show Pictures Without Copying Them (cooler)", "外接显示器：不复制画面直接显示（更凉）"},
    {"baldur_dp_rest", 0, 1, "Monitor: Sleep When Nobody Is There", "外接显示器：无人时休眠"},
    {"baldur_lid", 0, 2, "Power Button Closes the Lid", "电源键如同合盖"},
    {"baldur_cover", 0, 1, "Magnetic Cover Turns the Screen Off", "磁吸保护盖：合上熄屏，打开亮屏"},
    {"baldur_key_picture", 0, 1, "Power and Volume Down Together Take a Screenshot", "电源键和音量减键同时按下截屏"},
    {"baldur_bt_voice", 0, 3, "Microphone of Bluetooth Headsets (turn Bluetooth off and on)", "蓝牙耳机麦克风（需重新打开蓝牙）"},
    {"baldur_mirror", 0, 1, "Screen Mirroring (stays on until the next restart)", "屏幕镜像（开启后到下次重启前有效）"},
    {"baldur_app_password", 0, 1, "Programs Accept Your Password (Passwords, Safari)", "App 内可用密码验证（“密码”、Safari）"},
    {"baldur_touch_charger", 0, 1, "Tell the Touch Screen About the Charger", "触摸屏：告知正在充电"},
    {"baldur_charge_heat", 0, 2, "Charge Slower When Warm", "电池温热时放慢充电"},
};
enum { kTryCount = sizeof kTrySwitches / sizeof kTrySwitches[0] };
// 1 on, 0 off (or at a number in between, set in Terminal), -1: this kernel has no such switch.
static inline int try_state(int i) {
    const int now = kernel_switch(kTrySwitches[i].name, kTrySwitches[i].on);
    return now < 0 ? -1 : now == kTrySwitches[i].on;
}
// 0, or why not.
static inline int try_set(int i, int on) { return kernel_switch_set(kTrySwitches[i].name, on ? kTrySwitches[i].on : kTrySwitches[i].off); }
