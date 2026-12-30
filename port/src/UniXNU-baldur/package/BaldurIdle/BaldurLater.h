// SPDX-License-Identifier: BSD-2-Clause-Patent
#pragma once
namespace baldur_later {
void publish();                                 // once, by baldur_idle_start: the boot argument and the sysctls
void idle(unsigned self);                       // a core has nothing to do; interrupts masked, before it looks at its timer
void stand(unsigned self);                      // a core stands still for a sleep; interrupts masked, its timer may be somebody else's
}
