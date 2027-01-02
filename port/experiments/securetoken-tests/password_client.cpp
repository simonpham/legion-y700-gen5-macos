// SPDX-License-Identifier: BSD-2-Clause-Patent
// The password of an account, asked for by a program's dialog: the way of LocalAuthentication's coreauthd, see doubles.h. The record comes from
// test_app_password.py, made as the tablet's own account is: me.plist, other.plist (65281), large.plist (just small enough), larger.plist (just not).
#include "doubles.h"
#include <fstream>

static int g_on = 0;
extern "C" int native_aks_app_password_enabled(void) { return g_on; }

static const std::string kFolder = "/private/var/db/dslocal/nodes/Default/users";
static constexpr uint64_t kBag = (uint64_t)-501ll;
static Node *put(const char *name, Bytes bytes) {
    g_folders[kFolder].names.push_back(name);
    return &(g_files[kFolder + "/" + name] = Node{std::move(bytes)});
}
static Bytes packed(const Bytes &first, const Bytes &second) {
    Bytes out{2, 0, 0, 0};
    for (const Bytes *i : {&first, &second}) {
        for (int k = 0; k < 4; ++k) out.push_back((uint8_t)(i->size() >> (8 * k)));
        out.insert(out.end(), i->begin(), i->end());
        while (out.size() & 3) out.push_back(0);
    }
    return out;
}
static uint32_t check(const Bytes &password, const Bytes &to = {}, bool inContext = false, uint64_t bag = kBag) {
    const Answer a = call(42, {bag, 0, inContext}, 2, packed(password, to));
    assert(!g_open && !gPasswordLock->held);
    return a.rc;
}
static Bytes fileOf(const std::string &path) {
    std::ifstream file(path, std::ios::binary);
    return Bytes((std::istreambuf_iterator<char>(file)), {});
}
static std::map<std::string, int64_t> state(const Bytes &der) {
    std::map<std::string, int64_t> out;
    assert(der[0] == 0x31);
    size_t at = der[1] == 0x81 ? 3 : 2;
    assert(at + der[at - 1] == der.size());
    while (at < der.size()) {
        const uint8_t *e = &der[at], *v = e + 4 + e[3];
        assert(v[0] == 2 && v[1] && (v[1] == 1 || (v[2] != (v[3] & 0x80 ? 0xff : 0))));          // as short as DER wants it
        int64_t n = v[2] & 0x80 ? -1 : 0;
        for (uint8_t i = 0; i < v[1]; ++i) n = (int64_t)((uint64_t)n << 8 | v[2 + i]);
        out[std::string((const char *)e + 4, e[3])] = n;
        at += 2u + e[1];
    }
    return out;
}

int main(int count, char **word) {
    assert(count == 3);
    const std::string made = word[1];
    const Bytes record = fileOf(made + "/me.plist"), pw = text(word[2]), wrong = text("correct horsf"), none, handle(16, 0x7a), from(16, 0x55);
    const char *verify = "com.apple.keystore.device.verify", *device = "com.apple.keystore.device";
    task coreauthd{false, {verify, device}}, rootDaemon{true, {verify, device}}, onlyDevice{true, {device}}, onlyVerify{true, {verify}}, program{false, {}},
        notTrue{true, {std::string(verify) + "=text", device}};
    g_names = 8192;
    IOService *service = native_keyevents_allocate();
    service->start(nullptr);
    g_bootArgs["aks"] = 1;
    put("_www.plist", record);                  // macOS's own accounts are not looked at, whatever their number
    put(".GlobalPreferences.plist", record);
    put("nobody.plist", text("bplist00 and then nonsense, long enough to be looked at, as it seems"));
    put("readme.txt", record);
    Node *mine = put("me.plist", record);

    // 1. switch off: 42 is unsupported and the account's bag unknown, as before, and no file is read
    auto asBefore = [&](uint32_t answer) {
        CHECK(check(pw, handle) == answer);
        for (uint32_t s : {17u, 35u}) CHECK(call(s, {kBag}, -1, none).rc == 0xe00002f0 && state(call(s, {0}, -1, none).out)["bh"] == 0 && state(call(s, {}, -1, none).out)["sls"] == 3);
    };
    openAs(service, &coreauthd);
    asBefore(0xe00002c7);
    CHECK(!g_copyins && !g_acmCalls && g_log.empty());
    g_on = 1;
    CHECK(!check(pw, handle));                  // the switch counts at once, for who is connected already
    // 2. switch on: both entitlements, root or not; everybody else as before, and not before anything is looked at
    for (task *t : {&onlyDevice, &onlyVerify, &program, &notTrue}) {
        const unsigned copied = g_copyins, asked = g_acmCalls;
        openAs(service, t);
        asBefore(0xe00002c1);
        CHECK(g_copyins == copied && g_acmCalls == asked);
    }
    openAs(service, &rootDaemon);
    CHECK(!check(pw));
    openAs(service, &coreauthd);

    // 3. the state that brings LocalAuthentication here: open, with a password; the device's own stays what it was
    for (uint32_t s : {17u, 35u}) {
        auto mineNow = state(call(s, {kBag}, -1, none).out), devices = state(call(s, {0}, -1, none).out);
        CHECK(mineNow["bh"] == -501 && mineNow["sls"] == 0 && devices["bh"] == 0 && devices["sls"] == 3 && mineNow.size() == devices.size());
        CHECK(state(call(s, {(uint64_t)(uint32_t)-501}, -1, none).out)["bh"] == -501);
        CHECK(call(s, {(uint64_t)-502ll}, -1, none).rc == 0xe00002f0 && call(s, {(uint64_t)-88ll}, -1, none).rc == 0xe00002f0);
        CHECK(call(s, {kBag}, -1, none, 1).rc == 0xe00002c2);
    }

    // 4. right and wrong; the credential goes to the dialog's context only after a right one, and names the bag as selector 23 does
    const Bytes uuid = call(23, {0}, -1, none).out;
    CHECK(uuid.size() == 16);
    unsigned asked = g_acmCalls;
    CHECK(check(wrong, handle) == 0xe00002ce && check(none, handle) == 0xe00002ce && g_acmCalls == asked);
    CHECK(!check(pw) && g_acmCalls == asked);   // no context: nobody to tell
    CHECK(!check(pw, handle) && g_acmCalls == asked + 1);
    CHECK(g_acmCommand.size() == 88 && g_acmCommand[4] == 5 && !memcmp(&g_acmCommand[8], handle.data(), 16) && !memcmp(&g_acmCommand[68], uuid.data(), 16) && g_acmContext[0] == 0xfe);
    CHECK(check(pw, handle, false, (uint64_t)-502ll) == 0xe00002f0 && check(pw, handle, false, 0) == 0xe00002c2 && g_acmCalls == asked + 1);
    CHECK(check(pw, Bytes(15, 1)) == 0xe00002c2 && g_acmCalls == asked + 1);

    // 5. the password in a context, as 7 or as 5
    g_acmData = {{7, pw}, {5, wrong}};
    asked = g_acmCalls;
    CHECK(!check(from, handle, true) && g_acmCalls == asked + 2 && !memcmp(&g_acmCommand[8], handle.data(), 16));
    g_acmData = {{5, pw}};
    CHECK(!check(from, none, true));
    g_acmData = {{7, wrong}, {5, pw}};
    CHECK(check(from, handle, true) == 0xe00002ce);
    g_acmData.clear();
    CHECK(check(from, handle, true) == 0xe00002ce);          // nothing there: an empty password, and this account has one
    g_acmData = {{7, pw}};
    g_acmPretends = 257;
    CHECK(check(from, handle, true) == 0xe00002bc);          // a longer answer than there was room for
    g_acmPretends = 0;
    CHECK(check(pw, handle, true) == 0xe00002c2 && check(Bytes(15, 1), handle, true) == 0xe00002c2);
    CHECK(check(from, handle) == 0xe00002ce);                // and a context that is not said to be one is a password
    // the credential manager refuses, or is not there: no success
    g_acmAnswer = (IOReturn)0xe00002e2;
    CHECK(check(pw, handle) == 0xe00002bc && check(from, handle, true) == 0xe00002bc && !check(pw));
    g_acmThere = false;
    CHECK(check(pw, handle) == 0xe00002bc);
    g_acmThere = true; g_acmAnswer = 0;

    // 6. the record: root's, nobody else may write it, a file and no link, whole, once
    auto refused = [&] { return check(pw, handle) == 0xe00002f0 && call(17, {kBag}, -1, none).rc == 0xe00002f0; };
    const Node good = *mine;
    asked = g_acmCalls;
    mine->uid = 501; CHECK(refused()); *mine = good;
    mine->mode = 0100620; CHECK(refused()); *mine = good;
    mine->mode = 0100602; CHECK(refused()); *mine = good;
    mine->mode = 0060600; CHECK(refused()); *mine = good;
    mine->link = true; CHECK(refused()); *mine = good;
    for (int k : {1, 2, 3, 4}) { mine->failsAt = k; CHECK(refused()); *mine = good; }
    mine->bytes.clear(); CHECK(refused()); *mine = good;
    mine->bytes = fileOf(made + "/larger.plist"); CHECK(mine->bytes.size() == (1u << 20) + 1 && refused());
    mine->bytes = fileOf(made + "/large.plist"); CHECK(mine->bytes.size() == 1u << 20 && !check(pw)); *mine = good;
    CHECK(g_acmCalls == asked);
    mine->mode = 0100644; CHECK(!check(pw, handle)); *mine = good;
    put("twin.plist", record); CHECK(refused());                                     // two of them: whose password?
    g_files[kFolder + "/twin.plist"].uid = 501; CHECK(!check(pw));                   // the other is not root's: it does not count
    Folder &folder = g_folders[kFolder];
    for (int k : {1, 2, 3, 4, 5, 6, 9}) { folder.trouble = k; CHECK(refused()); }
    folder.trouble = 7; CHECK(!check(pw));
    folder.names.pop_back();
    folder.trouble = 0;
    folder.there = false; CHECK(refused()); folder.there = true;
    for (size_t each : {1u, 2u, 5u, 6u}) { folder.each = each; CHECK(!check(pw)); }
    const std::string longest = std::string(249, 'n') + ".plist";                    // no name can be longer than 255
    folder.names.back() = longest;
    g_files[kFolder + "/" + longest] = good;
    CHECK(!check(pw));
    folder.names.back() = "me.plist";

    // another account next to it: each has its own password and its own number
    put("other.plist", fileOf(made + "/other.plist"));
    CHECK(state(call(17, {(uint64_t)-65281ll}, -1, none).out)["bh"] == -65281 && state(call(17, {kBag}, -1, none).out)["bh"] == -501);
    CHECK(!check(text("battery staple"), none, false, (uint64_t)-65281ll) && check(pw, none, false, (uint64_t)-65281ll) == 0xe00002ce && !check(pw));

    // 7. wrong ones in a row: from the fifteenth on a wait of 5 s after each, for the right one too; and a right one starts again
    g_ticks = 24000000ull * 100;
    CHECK(!check(pw));
    for (int i = 0; i < 15; ++i) CHECK(check(wrong) == 0xe00002ce);
    CHECK(check(pw, handle) == 0xe00002d8 && check(wrong) == 0xe00002d8);
    g_ticks += 24000000ull * 5 - 1;
    CHECK(check(pw) == 0xe00002d8);
    g_ticks += 1;
    CHECK(check(wrong) == 0xe00002ce && check(pw) == 0xe00002d8);
    g_ticks += 24000000ull * 5;
    CHECK(!check(pw) && check(wrong) == 0xe00002ce && !check(pw));
    // a dialog that asks without a password in its context does not count, nor wait
    for (int i = 0; i < 40; ++i) CHECK(check(none) == 0xe00002ce);
    for (int i = 0; i < 15; ++i) CHECK(check(wrong) == 0xe00002ce);
    CHECK(check(none) == 0xe00002ce && check(wrong) == 0xe00002d8);
    g_ticks += 24000000ull * 5;
    CHECK(!check(pw));

    // 8. what does not hold together
    {
        uint64_t s[5] = {kBag, 0, 8, 100, 0}, o = 0;
        IOExternalMethodArguments a;
        a.scalarInput = s; a.scalarInputCount = 5;
        CHECK((uint32_t)g_client->externalMethod(42, &a) == 0xe00002c2);             // a bad address
        const Bytes ok = packed(pw, handle);
        g_userAt = ok.data(); g_userLength = ok.size();
        s[2] = (uint64_t)(uintptr_t)ok.data(); s[3] = ok.size();
        CHECK(!g_client->externalMethod(42, &a));
        s[1] = 1;
        CHECK((uint32_t)g_client->externalMethod(42, &a) == 0xe00002c7);             // the password before the last change: nobody keeps it
        s[1] = 0; s[3] = ok.size() - 4;
        CHECK((uint32_t)g_client->externalMethod(42, &a) == 0xe00002c2);
        s[3] = 1ull << 40;
        CHECK((uint32_t)g_client->externalMethod(42, &a) == 0xe00002c2);
        s[3] = ok.size(); a.scalarInputCount = 4;
        CHECK((uint32_t)g_client->externalMethod(42, &a) == 0xe00002c2);
        a.scalarInputCount = 5; a.scalarOutput = &o; a.scalarOutputCount = 1;
        CHECK((uint32_t)g_client->externalMethod(42, &a) == 0xe00002c2);
        IOExternalMethodArguments nothing;
        CHECK((uint32_t)g_client->externalMethod(42, &nothing) == 0xe00002c2);
    }
    CHECK(g_log.find("correct") == std::string::npos && g_log.find("user 501") != std::string::npos);
    g_client->clientClose(); g_client->release();
    service->release();
    CHECK(g_mallocs == g_frees && !g_open);
    printf("ok client: %u checks\n", g_checks);
}
