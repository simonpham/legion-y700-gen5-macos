#pragma once
#include <sys/dirent.h>
#include <sys/uio.h>
// trouble: 1 fails, 2 never ends and stands still, 6 nothing, and not the end, 7 the end is told by one more call that brings nothing (as it may be);
// of the last name only: 3 a record longer than what was read, 4 a name without its end, 5 a record of no length
inline int VNOP_READDIR(vnode_t v, uio_t u, int flags, int *last, int *entries, vfs_context_t) {
    assert(!flags && v->folder);
    Folder &f = *v->folder;
    if (f.trouble == 1) return 5;
    const int64_t from = u->offset;
    for (size_t k = 0; k < f.each && u->offset < (int64_t)f.names.size(); ++k) {
        const std::string &name = f.names[(size_t)u->offset++];
        const size_t n = (8 + name.size() + 1 + 3) & ~size_t(3);
        assert(n <= u->left);
        dirent e{};
        e.d_ino = 5; e.d_type = 8; e.d_namlen = (uint8_t)name.size(); e.d_reclen = (uint16_t)n;
        memcpy(e.d_name, name.data(), name.size());
        const bool last = u->offset == (int64_t)f.names.size();
        if (last && f.trouble == 3) e.d_reclen = 8192;
        if (last && f.trouble == 4) memset(e.d_name + name.size(), 'x', n - 8 - name.size());
        if (last && f.trouble == 5) e.d_reclen = 0;
        memcpy(u->to, &e, n);
        u->to += n; u->left -= n; ++*entries;
    }
    *last = f.trouble != 2 && f.trouble != 6 && u->offset >= (int64_t)f.names.size();
    if (f.trouble == 2) u->offset = 0;
    if (f.trouble == 7) *last = u->offset == from;
    return 0;
}
