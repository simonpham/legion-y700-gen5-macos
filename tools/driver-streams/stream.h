// Prints a number for every command stream the emitter gives a test, so that two drivers can be compared.
#include <cstdint>
#include <cstdio>
#include "native_metal/command_batch.h"
#include "pm4_a740/pm4_a740_cabi.h"
#include "pm4_a8xx/pm4_a8xx_cabi.h"
inline NmEmitStatus streamed(const char *how, NmEmitStatus st, const NmPm4SegmentedResult *r) {
    uint64_t h = 1469598103934665603ull;
    auto add = [&](const uint32_t *w, uint32_t n) { for (uint32_t i = 0; i < n; ++i) h = (h ^ w[i]) * 1099511628211ull; h = (h ^ n) * 1099511628211ull; };
    if (st == NM_EMIT_OK && r) { add(r->words, r->word_count); add(r->ib2_words, r->ib2_word_count); }
    std::printf("STREAM %s %d %u %u %016llx\n", how, int(st), st == NM_EMIT_OK && r ? r->word_count : 0u, st == NM_EMIT_OK && r ? r->ib2_word_count : 0u, (unsigned long long)h);
    return st;
}
inline NmEmitStatus streamed_owned(const uint8_t *b, size_t n, uint64_t g, const NmPm4EmitConfig *c, NmPm4SegmentedResult *r) { return streamed("own", nm_pm4_a8xx_emit_batch_inprocess(b, n, g, c, r), r); }
inline NmEmitStatus streamed_borrowed(const uint8_t *b, size_t n, uint64_t g, const NmPm4EmitConfig *c, NmPm4SegmentedResult *r) { return streamed("bor", nm_pm4_a8xx_emit_batch_inprocess_borrowed(b, n, g, c, r), r); }
#define nm_pm4_a8xx_emit_batch_inprocess streamed_owned
#define nm_pm4_a8xx_emit_batch_inprocess_borrowed streamed_borrowed
