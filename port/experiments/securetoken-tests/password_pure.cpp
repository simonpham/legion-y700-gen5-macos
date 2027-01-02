// SPDX-License-Identifier: BSD-2-Clause-Patent
// Runs NativeKeyStorePassword.h for test_app_password.py: one command per line in, one answer per line out. Bytes are hex, "-" is empty.
#include "NativeKeyStorePassword.h"
#include <cstdio>
#include <cstdlib>
#include <iostream>
#include <memory>
#include <sstream>
#include <string>
#include <vector>
namespace ap = unixnu::account_password;
namespace st = unixnu::secure_token;
using Bytes = std::vector<uint8_t>;

static Bytes unhex(const std::string &s) {
    Bytes b;
    if (s != "-") for (size_t i = 0; i + 1 < s.size(); i += 2) b.push_back((uint8_t)strtoul(s.substr(i, 2).c_str(), nullptr, 16));
    return b;
}
static std::string hex(const uint8_t *p, size_t n) {
    static const char digit[] = "0123456789abcdef";
    std::string s;
    for (size_t i = 0; i < n; ++i) { s += digit[p[i] >> 4]; s += digit[p[i] & 15]; }
    return n ? s : "-";
}
// An exact-size heap copy, so that the address sanitizer sees a read one byte past the input.
static std::unique_ptr<uint8_t[]> exact(const Bytes &b) {
    std::unique_ptr<uint8_t[]> p(new uint8_t[b.size() ? b.size() : 1]);
    if (!b.empty()) memcpy(p.get(), b.data(), b.size());
    return p;
}
static std::string read(const Bytes &b) {       // what a record says: its user and its hash
    auto copy = exact(b);
    ap::PropertyList record;
    uint32_t uid = 0;
    ap::Hash hash;
    if (!record.open(copy.get(), b.size())) return "closed";
    std::string s = ap::recordUser(record, uid) ? std::to_string(uid) : "-";
    return s + (ap::recordHash(record, hash) ? " " + hex(hash.entropy, 128) + " " + hex(hash.salt, 32) + " " + std::to_string(hash.rounds) : " -");
}

int main() {
    std::string line, op, a, b;
    while (std::getline(std::cin, line)) {
        std::istringstream in(line);
        in >> op;
        if (op == "record") { in >> a; std::cout << read(unhex(a)) << "\n";
        } else if (op == "matches") {
            in >> a >> b;
            const Bytes r = unhex(a), pw = unhex(b);
            ap::PropertyList record;
            ap::Hash hash;
            std::cout << (record.open(r.data(), r.size()) && ap::recordHash(record, hash) && ap::matches(hash, {pw.data(), pw.size()})) << "\n";
        } else if (op == "account") {
            uint64_t bag;
            uint32_t uid = 0;
            in >> bag;
            std::cout << (ap::accountOf(bag, uid) ? std::to_string(uid) : "no") << "\n";
        } else if (op == "call") {              // call outputs scalars...
            uint32_t outs;
            in >> outs;
            std::vector<uint64_t> s;
            for (uint64_t v; in >> v;) s.push_back(v);
            ap::Asked asked;
            const uint32_t rc = ap::checkPasswordCall(s.empty() ? nullptr : s.data(), (uint32_t)s.size(), outs, asked);
            std::cout << std::hex << rc << std::dec << " " << asked.uid << " " << asked.inContext << "\n";
        } else if (op == "unpack") {
            ap::Asked asked;
            in >> asked.inContext >> a;
            const Bytes m = unhex(a);
            auto copy = exact(m);
            if (ap::unpack(copy.get(), m.size(), asked)) std::cout << hex(asked.password.p, asked.password.n) << " " << hex(asked.credentialTo.p, asked.credentialTo.n) << "\n";
            else std::cout << "no\n";
        } else if (op == "messages") {
            uint32_t which;
            in >> a >> b >> which;
            const Bytes handle = unhex(a), bag = unhex(b);
            uint8_t credential[ap::kAcmPassphraseBytes], data[ap::kAcmGetDataBytes];
            ap::encodePassphrase(credential, handle.data(), bag.data());
            ap::encodeGetData(data, handle.data(), which);
            std::cout << hex(credential, sizeof credential) << " " << hex(data, sizeof data) << "\n";
        } else if (op == "wrong") {             // times at which a wrong password comes, r for a right one: which are looked at
            ap::Wrong wrong;
            std::string s;
            for (; in >> a;) {
                if (a == "r") { wrong.right(); continue; }
                s += wrong.admit(strtoull(a.c_str(), nullptr, 10)) ? '1' : '0';
            }
            std::cout << s << "\n";
        } else if (op == "noise") {             // a record, changed and cut in many ways: read or refused, never past its end (the sanitizers look)
            uint32_t rounds, good = 0;
            in >> rounds >> a;
            const Bytes r = unhex(a);
            for (uint32_t i = 0; i < rounds; ++i) {
                Bytes m = r;
                for (uint32_t k = 1 + arc4random_uniform(4); k; --k) {
                    // the structure sits at the end: the table, and the 32 bytes that say where it is
                    const size_t at = arc4random_uniform(2) ? m.size() - 1 - arc4random_uniform(100) : arc4random_uniform((uint32_t)m.size());
                    static const uint8_t likely[] = {0, 1, 0x0f, 0x10, 0x13, 0x4f, 0x5f, 0x7f, 0x80, 0xa1, 0xdf, 0xff};
                    m[at] = arc4random_uniform(2) ? likely[arc4random_uniform(sizeof likely)] : (uint8_t)arc4random();
                }
                if (!arc4random_uniform(8)) m.erase(m.begin() + 8 + arc4random_uniform((uint32_t)m.size() - 50), m.begin() + (long)m.size() - 32);
                good += read(m).size() > 200;
            }
            std::cout << good << "\n";
        } else { std::cout << "?\n"; }
        std::cout.flush();
    }
}
