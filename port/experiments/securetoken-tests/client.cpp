// SPDX-License-Identifier: BSD-2-Clause-Patent
// The calls for a user's SecureToken, and everything else as it was: see doubles.h.
#include "doubles.h"

static Bytes seq(std::initializer_list<Bytes> items) {
    auto head = [](uint8_t tag, size_t n) {
        Bytes h{tag};
        if (n >= 256) { h.push_back(0x82); h.push_back((uint8_t)(n >> 8)); } else if (n >= 128) h.push_back(0x81);
        h.push_back((uint8_t)n);
        return h;
    };
    Bytes body;
    for (auto &i : items) { Bytes h = head(4, i.size()); body.insert(body.end(), h.begin(), h.end()); body.insert(body.end(), i.begin(), i.end()); }
    Bytes out = head(0x30, body.size());
    out.insert(out.end(), body.begin(), body.end());
    return out;
}
static Bytes blobOf(const Answer &a) { assert(!a.rc && a.out.size() == 133 + 1); return Bytes(a.out.begin() + 6, a.out.end()); }

int main() {
    const char *fv = "com.apple.keystore.filevault", *ds = "com.apple.keystore.domain.select";
    task opendirectoryd{true, {fv, ds}}, syspolicyd{true, {fv}}, rootShell{true, {}}, entitledUser{false, {fv, ds}}, onlyDomain{true, {ds}},
        wrongType{true, {std::string(fv) + "=text"}};
    IOService *service = native_keyevents_allocate();
    const Bytes params(24, 0), user(16, 0x11), token(16, 0x22), pw = text("correct horse"), wrong = text("correct horsf"), none, zero16(16, 0), handle(16, 0x7a);
    const uint32_t sels[] = {74, 75, 76, 77, 78, 84, 85};
    g_bootArgs["aks"] = 1;

    // 1. switch off, absent, or not 1: as before, for everyone, and nobody's entitlements are even read
    auto everything = [&](uint32_t expected) {
        const Bytes d3 = seq({params, pw, user}), d4 = seq({params, none, none, token}), d5 = seq({params, pw, none, user, pw}), d1 = seq({params}), d2 = seq({params, pw});
        CHECK(call(76, {0}, 1, d3).rc == expected);
        CHECK(call(74, {}, 0, d4).rc == expected);
        CHECK(call(75, {2}, 0, d5).rc == expected);
        CHECK(call(77, {}, 0, d5).rc == expected);
        CHECK(call(78, {2}, -1, d1, 1).rc == expected);
        CHECK(call(84, {17, 0}, 2, d4).rc == expected);
        CHECK(call(85, {}, -1, d2).rc == expected);
    };
    for (int v : {-1, 0, 2}) {
        g_bootArgs.erase("baldur-securetoken");
        if (v >= 0) g_bootArgs["baldur-securetoken"] = (unsigned)v;
        for (task *t : {&opendirectoryd, &rootShell, &entitledUser}) { openAs(service, t); everything(0xe00002c7); }
    }
    CHECK(!g_entitlementReads && !g_mallocs && !g_copyins && !g_acmCalls && g_log.empty());

    // 2. switch on: root and the entitlement, both; not before any input is looked at
    g_bootArgs["baldur-securetoken"] = 1;
    for (task *t : {&rootShell, &entitledUser, &onlyDomain, &wrongType}) { openAs(service, t); everything(0xe00002e2); }
    CHECK(!g_copyins && !g_mallocs);
    openAs(service, &syspolicyd);
    CHECK(call(75, {2}, 0, seq({params, pw, none, none, none})).rc == 0xe00002e2);   // console domain: one more entitlement
    CHECK(call(78, {2}, -1, seq({params}), 1).size == 128);

    // 3. what opendirectoryd does: sizes, new verifier, unbound token, bind, verify
    openAs(service, &opendirectoryd);
    CHECK(call(78, {1}, -1, seq({params}), 1).size == 128 && call(78, {3}, -1, seq({params}), 1).rc == 0xe00002c2);
    CHECK(call(84, {17, 0}, 2, seq({params, none, none, none})).rc == 0xe00002e6);
    const Bytes verifier = blobOf(call(76, {0}, 1, seq({params, pw, user})));
    const Bytes unbound = blobOf(call(74, {}, 0, seq({params, none, none, token})));
    const Bytes bound = blobOf(call(84, {3, 0}, 2, seq({params, pw, verifier, unbound})));
    const Bytes direct = blobOf(call(74, {}, 0, seq({params, pw, verifier, token})));
    CHECK(call(84, {3, 0}, 2, seq({params, wrong, verifier, unbound})).rc == 0xe00002ce);
    CHECK(call(74, {}, 0, seq({params, wrong, verifier, token})).rc == 0xe00002ce);
    CHECK(!g_acmCalls);
    for (const Bytes *t : {&bound, &direct}) {
        Answer a = call(75, {2}, 0, seq({params, pw, verifier, *t, none}));
        CHECK(a.rc == 0 && a.out == (Bytes{0x30, 0x00}));
    }
    CHECK(!g_acmCalls);
    // the token of "Open Anyway": with the handle of its LAContext
    CHECK(call(75, {2}, 0, seq({params, pw, verifier, bound, handle})).rc == 0 && g_acmCalls == 1);
    CHECK(g_acmCommand.size() == 112 && !memcmp(&g_acmCommand[8], handle.data(), 16) && !memcmp(&g_acmCommand[60], user.data(), 16) &&
          !memcmp(&g_acmCommand[76], token.data(), 16) && g_acmContext[0] == 0xfe && g_acmContext[12] == 5);
    // wrong password, empty password, unbound token, someone else's token, zero or short handle: refused, and the credential manager hears nothing
    const Bytes other = blobOf(call(76, {0}, 1, seq({params, text("other"), Bytes(16, 0x33)})));
    CHECK(call(75, {2}, 0, seq({params, wrong, verifier, bound, handle})).rc == 0xe00002ce);
    CHECK(call(75, {2}, 0, seq({params, none, verifier, bound, handle})).rc == 0xe00002ce);
    CHECK(call(75, {2}, 0, seq({params, pw, verifier, unbound, handle})).rc == 0xe00002ce);
    CHECK(call(75, {2}, 0, seq({params, text("other"), other, bound, handle})).rc == 0xe00002ce);
    CHECK(call(75, {2}, 0, seq({params, pw, verifier, bound, zero16})).rc == 0xe00002c2);
    CHECK(call(75, {2}, 0, seq({params, pw, verifier, bound, Bytes(15, 1)})).rc == 0xe00002c2);
    CHECK(call(75, {2}, 0, seq({params, pw, bound, verifier, handle})).rc == 0xe00002bc);
    CHECK(call(75, {1ull << 32}, 0, seq({params, pw, verifier, bound, handle})).rc == 0xe00002c2);
    CHECK(g_acmCalls == 1);
    // password right, but the credential manager is not there or refuses: no success
    g_acmAnswer = (IOReturn)0xe00002e2;
    CHECK(call(75, {2}, 0, seq({params, pw, verifier, bound, handle})).rc == 0xe00002bc);
    g_acmThere = false;
    CHECK(call(75, {2}, 0, seq({params, pw, verifier, bound, handle})).rc == 0xe00002bc);
    g_acmThere = true; g_acmAnswer = 0;

    // 4. password change: the token goes on, the old password and the old verifier with the new password do not
    const Bytes pw2 = text("battery staple");
    CHECK(call(77, {}, 0, seq({params, wrong, verifier, user, pw2})).rc == 0xe00002ce);
    const Bytes verifier2 = blobOf(call(77, {}, 0, seq({params, pw, verifier, user, pw2})));
    CHECK(call(75, {2}, 0, seq({params, pw2, verifier2, bound, none})).rc == 0);
    CHECK(call(75, {2}, 0, seq({params, pw, verifier2, bound, none})).rc == 0xe00002ce);
    CHECK(call(75, {2}, 0, seq({params, pw2, verifier, bound, none})).rc == 0xe00002ce);

    // 5. state of a blob, also by descriptor; and inputs that must not get through
    Answer state = call(85, {}, -1, seq({params, verifier}));
    CHECK(state.rc == 0 && state.out[0] == 0x31 && call(85, {}, -1, seq({params, verifier}), 0, 4096, true).out == state.out);
    CHECK(call(85, {}, -1, seq({params, verifier}), 0, 16).rc == 0xe00002db);        // too little room for the answer
    CHECK(call(76, {0}, 1, Bytes(4097, 0x30)).rc == 0xe00002c2 && call(85, {}, -1, Bytes(4097, 0x30)).rc == 0xe00002c2);
    CHECK(call(76, {0}, 1, Bytes(4096, 0x30)).rc == 0xe00002c2 && call(85, {}, -1, none).rc == 0xe00002c2);
    CHECK(call(76, {0}, 1, seq({params, Bytes(1025, 'a'), user})).rc == 0xe00002c2);
    CHECK(call(76, {0}, 1, seq({params, pw, Bytes(15, 1)})).rc == 0xe00002c2);
    Bytes acmForm = params; acmForm[8] = 4;                                          // "the passcode is an ACM handle"
    CHECK(call(75, {2}, 0, seq({acmForm, pw, verifier, bound, none})).rc == 0xe00002c7);
    {   // bad pointer, zero length, wrong counts, scalar output nobody asked for
        uint64_t s[4] = {0, 8, 100, 0}, o = 0;
        IOExternalMethodArguments a;
        a.scalarInput = s; a.scalarInputCount = 3;
        CHECK((uint32_t)g_client->externalMethod(76, &a) == 0xe00002c2);
        s[2] = 0; s[1] = (uint64_t)(uintptr_t)pw.data();
        CHECK((uint32_t)g_client->externalMethod(76, &a) == 0xe00002c2);
        a.scalarInputCount = 2;
        CHECK((uint32_t)g_client->externalMethod(76, &a) == 0xe00002c2);
        a.scalarInputCount = 3; s[2] = 4; a.scalarOutput = &o; a.scalarOutputCount = 1;
        CHECK((uint32_t)g_client->externalMethod(76, &a) == 0xe00002c2);
        IOExternalMethodArguments nothing;
        for (uint32_t sel : sels) CHECK((uint32_t)g_client->externalMethod(sel, &nothing) == 0xe00002c2);
    }
    // 6. a client that opened while the switch was off gets nothing later; and the other selectors do not care about the switch
    g_bootArgs["baldur-securetoken"] = 0; openAs(service, &opendirectoryd); g_bootArgs["baldur-securetoken"] = 1;
    everything(0xe00002e2);
    CHECK(g_log.find("correct") == std::string::npos && g_log.find("0xe00002ce") != std::string::npos);
    g_client->clientClose(); g_client->release();
    service->release();
    CHECK(g_mallocs == g_frees);
    printf("ok client: %u checks\n", g_checks);
}
