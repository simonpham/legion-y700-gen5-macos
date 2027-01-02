// SPDX-License-Identifier: BSD-2-Clause-Patent
// baldur-app-password=1 on the boot line, or debug.baldur_app_password=1 while it runs: the key store checks the account's password for the dialogs
// programs show (Passwords, Safari, LAContext). Without it they ask again although the password is right. What it does is in UniXNU's
// AppleKeyStoreState, NativeKeyStorePassword.h (our patch unixnu/0015); the services that ask see the change with their next question.
#include <pexpert/pexpert.h>
#include "../BaldurPlatform/BaldurSwitch.h"

namespace {
uint32_t gOn;
struct sysctl_oid gOid;

int appPasswordSysctl(struct sysctl_oid *oid, void *, int, struct sysctl_req *request)
{
    uint32_t wanted;
    int changed;
    const int error = baldur_switch::number(oid, request, __atomic_load_n(&gOn, __ATOMIC_RELAXED), 0, 1, &wanted, &changed);
    if (!error && changed) __atomic_store_n(&gOn, wanted, __ATOMIC_RELAXED);
    return error;
}
}  // namespace

extern "C" int native_aks_app_password_enabled(void)
{
    return (int)__atomic_load_n(&gOn, __ATOMIC_RELAXED);
}

extern "C" void baldur_app_password_start(void)
{
    unsigned v = 0;
    gOn = PE_parse_boot_argn("baldur-app-password", &v, sizeof v) && v == 1;
    baldur_switch::publish(gOid, "baldur_app_password", appPasswordSysctl, "1: the key store checks the account's password for programs' dialogs", baldur_switch::Who::Screen);
}
