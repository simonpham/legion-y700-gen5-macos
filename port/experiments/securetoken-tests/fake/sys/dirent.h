#pragma once
#include <cstdint>
struct dirent { uint32_t d_ino; uint16_t d_reclen; uint8_t d_type, d_namlen; char d_name[256]; };       // the kernel's
