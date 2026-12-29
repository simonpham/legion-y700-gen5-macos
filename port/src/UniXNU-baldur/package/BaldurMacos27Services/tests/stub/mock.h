/* SPDX-License-Identifier: BSD-2-Clause-Patent */
/* The little of the kernel that AppleKeyStoreHooks.cpp needs beside its counters: no device tree, no boot words. */
#pragma once
#include <stddef.h>
#include <stdint.h>
static int *gIODTPlane [[maybe_unused]];
struct OSObject {void release() {}};
struct OSData : OSObject {unsigned getLength() {return 0;} const void *getBytesNoCopy() {return nullptr;}};
#define OSDynamicCast(type, object) static_cast<type *>(object)
struct IORegistryEntry : OSObject {static IORegistryEntry *fromPath(const char *, int *) {return nullptr;} OSObject *getProperty(const char *) {return nullptr;}};
extern "C" inline bool PE_parse_boot_argn(const char *, void *, int) {return false;}
