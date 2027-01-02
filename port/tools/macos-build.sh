# The macOS build everything here is made for: the only place with its name. Another one: BALDUR_MACOS=macos-27.3.1-26C91 before the command.
MACOS=${BALDUR_MACOS:-macos-27.3-26C5035r}
MACOS_BUILD=${MACOS##*-}
MACOS_OUT=src/UniXNU/out/baldur/$MACOS/baldur_macos
# The file on the tablet that holds this macOS and the user's volume: path (its name in Android), extents.txt (where it lies, from tools/pinfile) and
# data-seed.img (the volume's seed, which its changes are bound to). Each macOS has its own, so that a new one never touches the one before it.
MACOS_DISK=local/disks/$MACOS
# The table of that place, which the kernel is built with. An image belongs to its file; without one there is nothing to build for.
disk_table() { python3 -I src/UniXNU-baldur/tools/pinned-extents-header.py $MACOS_DISK/extents.txt src/ShengUfs/PinnedExtentsTable.h; }
