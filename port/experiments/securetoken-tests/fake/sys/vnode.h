// A small tree of files in memory: what NativeKeyStorePasswordCalls.h uses of the kernel's file system.
#pragma once
#include <cassert>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <map>
#include <string>
#include <vector>
struct Node { std::vector<uint8_t> bytes; uint32_t uid = 0, mode = 0100600; bool link = false; int failsAt = 0; };   // failsAt: 1 open, 2 attributes, 3 read, 4 read short
struct Folder { std::vector<std::string> names; bool there = true; int trouble = 0; size_t each = 3; };               // trouble: see VNOP_READDIR; each: names per call
extern std::map<std::string, Node> g_files;              // by whole path
extern std::map<std::string, Folder> g_folders;
extern int g_open;
struct vnode { Node *file = nullptr; Folder *folder = nullptr; };
using vnode_t = vnode *;
using vfs_context_t = int;
#define NULLVP nullptr
#define FREAD 1
#define VNODE_LOOKUP_NOFOLLOW 1
#define IO_NOAUTH 1
enum { UIO_READ, UIO_SYSSPACE };
struct vnode_attr { int wanted, got; uint32_t va_uid, va_mode; uint64_t va_data_size; };
#define VATTR_INIT(a) (*(a) = {})
#define VATTR_WANTED(a, f) ((a)->wanted |= k_##f)
#define VATTR_IS_SUPPORTED(a, f) (((a)->got & k_##f) != 0)
enum { k_va_uid = 1, k_va_mode = 2, k_va_data_size = 4 };
inline vfs_context_t vfs_context_kernel() { return 7; }
inline int vfs_context_ucred(vfs_context_t) { return 8; }
inline int vfs_context_proc(vfs_context_t) { return 9; }
inline int vnode_open(const char *path, int mode, int, int flags, vnode_t *v, vfs_context_t c) {
    assert(mode == FREAD && flags == VNODE_LOOKUP_NOFOLLOW && c == 7);
    auto d = g_folders.find(path);
    auto f = g_files.find(path);
    if (d != g_folders.end() && d->second.there) *v = new vnode{nullptr, &d->second};
    else if (f != g_files.end() && !f->second.link && f->second.failsAt != 1) *v = new vnode{&f->second, nullptr};
    else return 2;
    ++g_open;
    return 0;
}
inline int vnode_close(vnode_t v, int mode, vfs_context_t) { assert(mode == FREAD); delete v; --g_open; return 0; }
inline int vnode_isreg(vnode_t v) { return v->file && (v->file->mode & 0170000) == 0100000; }
inline int vnode_isdir(vnode_t v) { return v->folder && v->folder->trouble != 9; }
inline int vnode_getattr(vnode_t v, vnode_attr *a, vfs_context_t) {
    assert(a->wanted == 7);
    a->got = v->file->failsAt == 2 ? 6 : 7;
    a->va_uid = a->got & 1 ? v->file->uid : 0; a->va_mode = v->file->mode; a->va_data_size = v->file->bytes.size();
    return 0;
}
inline int vn_rdwr(int way, vnode_t v, char *to, int n, int64_t at, int, int, int, int *missing, int) {
    assert(way == UIO_READ && !at && (size_t)n <= v->file->bytes.size());
    memcpy(to, v->file->bytes.data(), (size_t)n);
    *missing = v->file->failsAt == 4;
    return v->file->failsAt == 3 ? 5 : 0;
}
