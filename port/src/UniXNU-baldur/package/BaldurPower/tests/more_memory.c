// SPDX-License-Identifier: BSD-2-Clause-Patent
// Host test: scripts/run-host-tests.sh more_memory. baldur-more-memory's ranges: the arithmetic, the check against the owners, the loader's table.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "baldur_more_memory.h"
#define CHECK(x) do { if (!(x)) { printf("line %d: %s\n", __LINE__, #x); exit(1); } } while (0)

typedef struct baldur_range R;
static const uint64_t kWindow = 0x8c0000000ull, kWindowEnd = 0xbfee00000ull;

static struct baldur_more_run judge(R r, const struct baldur_owner *now, size_t owners, const R *listed, size_t count)
{
	return baldur_run_judge(r, baldur_more_owners, BALDUR_MORE_OWNERS, now, owners, listed, count);
}

static void ranges(void)
{
	const R a = { 0x1000, 0x3000 };
	CHECK(baldur_range_whole(a) && baldur_range_pages(a) == 2);
	CHECK(!baldur_range_whole((R){ 0x1000, 0x1000 }) && !baldur_range_whole((R){ 0x3000, 0x1000 }) && !baldur_range_whole((R){ 0x1000, 0x2800 }) &&
	    !baldur_range_whole((R){ 0x1800, 0x3000 }));
	CHECK(baldur_range_pages((R){ 0x3000, 0x1000 }) == 0 && baldur_range_mib((R){ 0x3000, 0x1000 }) == 0);
	CHECK(!baldur_range_overlaps(a, (R){ 0, 0x1000 }) && !baldur_range_overlaps(a, (R){ 0x3000, 0x4000 }));         /* neighbours */
	CHECK(baldur_range_overlaps(a, (R){ 0, 0x1001 }) && baldur_range_overlaps(a, (R){ 0x2fff, 0x4000 }));           /* one byte */
	CHECK(baldur_range_overlaps(a, (R){ 0x1800, 0x1801 }) && baldur_range_overlaps(a, (R){ 0, ~0ull }) && baldur_range_overlaps(a, a));
	CHECK(!baldur_range_overlaps(a, (R){ 0x2000, 0x2000 }) && !baldur_range_overlaps((R){ 0x3000, 0x1000 }, a));    /* empty ones */
}

static void covered(void)
{
	const R r = { 0x10000, 0x20000 };
	CHECK(!baldur_range_covered(r, NULL, 0));
	CHECK(baldur_range_covered(r, (R[]){ { 0x10000, 0x20000 } }, 1) && baldur_range_covered(r, (R[]){ { 0, ~0ull } }, 1));
	CHECK(!baldur_range_covered(r, (R[]){ { 0x11000, 0x20000 } }, 1) && !baldur_range_covered(r, (R[]){ { 0x10000, 0x1f000 } }, 1));
	CHECK(baldur_range_covered(r, (R[]){ { 0x1c000, 0x30000 }, { 0x14000, 0x1c000 }, { 0x8000, 0x14000 } }, 3));    /* touching, the last first */
	CHECK(baldur_range_covered(r, (R[]){ { 0x8000, 0x18000 }, { 0x12000, 0x16000 }, { 0x17000, 0x21000 } }, 3));    /* overlapping */
	CHECK(!baldur_range_covered(r, (R[]){ { 0x8000, 0x18000 }, { 0x18001, 0x21000 } }, 2));                         /* a byte is missing */
	CHECK(!baldur_range_covered((R){ 0x20000, 0x10000 }, (R[]){ { 0, ~0ull } }, 1));
	CHECK(!baldur_range_covered(r, (R[]){ { 0x20000, 0x10000 }, { 0, 0 } }, 2));                                    /* broken entries */
}

static void tablet(void)
{
	const R high = baldur_more_runs[0], low = baldur_more_runs[1], all[] = { { 0x880000000ull, 0x8af6f0000ull }, { 0x8b0000000ull, 0x8b8500000ull } };	/* as this firmware's map says (round 121) */
	const struct baldur_owner now[] = { { { kWindow, kWindowEnd }, "macOS already" } };

	CHECK(BALDUR_MORE_LOW == 2 && baldur_range_mib(high) == 662 && baldur_range_mib(low) == 133);
	CHECK(baldur_range_pages(high) + baldur_range_pages(low) == 169472 + 34048);
	/* the first run as Android's boot loader lists it is somebody else's in part, whatever the firmware's map says; the second is nobody's */
	struct baldur_more_run run = judge((R){ 0x880000000ull, high.end }, now, 1, all, 2);
	CHECK(run.state == BALDUR_RUN_OWNED && run.owner.range.base == 0x880000000ull && strstr(run.owner.name, "lcp_dare"));
	const struct baldur_range lent = run.owner.range;
	run = judge(low, now, 1, all, 2);
	CHECK(run.state == BALDUR_RUN_FREE && run.owner.name == NULL && run.range.base == low.base && run.range.end == low.end);
	/* what is left of the first run behind that owner is free */
	CHECK(judge(high, now, 1, all, 2).state == BALDUR_RUN_FREE && high.base == lent.end);
	/* a page more on any side is not */
	CHECK(judge((R){ high.base - 4096, high.end }, now, 1, all, 2).state == BALDUR_RUN_OWNED);
	CHECK(judge((R){ high.base, high.end + 4096 }, now, 1, all, 2).state == BALDUR_RUN_OWNED);
	CHECK(judge((R){ low.base - 4096, low.end }, now, 1, all, 2).state == BALDUR_RUN_OWNED);
	CHECK(judge((R){ low.base, low.end + 4096 }, now, 1, all, 2).state == BALDUR_RUN_OWNED);
	CHECK(judge((R){ kWindow - 4096, kWindow + 4096 }, now, 1, all, 2).state == BALDUR_RUN_OWNED);
	CHECK(judge((R){ kWindow, kWindow + 4096 }, now, 1, all, 2).state == BALDUR_RUN_OWNED);
	/* the RAM disk inside the run: the loader's table may call it free all the same */
	const struct baldur_owner disk[] = { now[0], { { low.base + 0x4000000, low.base + 0x4001000 }, "the RAM disk" } };
	run = judge(low, disk, 2, all, 2);
	CHECK(run.state == BALDUR_RUN_OWNED && !strcmp(run.owner.name, "the RAM disk"));
	/* no table, an empty one, a hole of one page in it, a run that ends earlier (other tablets of this chip) */
	CHECK(judge(low, now, 1, NULL, 0).state == BALDUR_RUN_NO_TABLE);
	CHECK(judge(low, now, 1, all, 0).state == BALDUR_RUN_NOT_LISTED);
	CHECK(judge(low, now, 1, (R[]){ { low.base, 0x8b5500000ull }, { 0x8b5501000ull, low.end } }, 2).state == BALDUR_RUN_NOT_LISTED);
	CHECK(judge(low, now, 1, (R[]){ { low.base, 0x8b6400000ull } }, 1).state == BALDUR_RUN_NOT_LISTED);
	CHECK(judge((R){ low.base, low.base + 100 }, now, 1, all, 2).state == BALDUR_RUN_BROKEN);
	/* the owners below 4 GB and the gaps are whole ranges and touch the runs without a page between them */
	for (size_t i = 0; i < BALDUR_MORE_OWNERS; i++) {
		CHECK(baldur_range_whole(baldur_more_owners[i].range) && baldur_more_owners[i].name);
		CHECK(!baldur_range_overlaps(baldur_more_owners[i].range, low));
	}
	const struct baldur_owner *last = baldur_more_owners + BALDUR_MORE_OWNERS - 2;
	CHECK(last[0].range.base == high.end && last[0].range.end == low.base && last[1].range.base == low.end && last[1].range.end == kWindow);
}

/* The runs below 4 GB, against what this tablet's device tree reserves without letting Linux use it, and against Linux's own list of ordinary memory. */
static void below(void)
{
	static const R reserved[] = { { 0x80000000, 0x82478000 }, { 0x824a0000, 0x825a0000 }, { 0x82700000, 0x8a980000 }, { 0x8aa00000, 0x9959c000 },
	    { 0x99600000, 0x9ce80000 }, { 0x9fc80000, 0x9ffe0000 }, { 0xa0050000, 0xa0910000 }, { 0xa1380000, 0xa5a00000 }, { 0xc2000000, 0xc20c0000 },
	    { 0xd7800000, 0xd79c0000 }, { 0xd7a00000, 0xd7c00000 }, { 0xd8000000, 0xd8800000 }, { 0xf3800000, 0xf7800000 }, { 0xf7c00000, 0xff300000 }, { 0xff800000, 0x100000000 } };
	static const R linux_uses[] = { { 0x9ce80000, 0x9fc80000 }, { 0xa5a00000, 0xc2000000 }, { 0xc20c0000, 0xd7800000 }, { 0xdfda0000, 0xff800000 } };
	static const R ours[] = { { 0xac000000, 0xac010000 }, { 0xb0000000, 0xb8000000 }, { 0xba000000, 0xbe000000 }, { 0xbe000000, 0xc2000000 } };  /* sound, Wi-Fi, panel, monitor */
	const struct baldur_owner now[] = { { { kWindow, kWindowEnd }, "macOS already" } };
	uint32_t mib = 0;

	for (unsigned i = BALDUR_MORE_LOW; i < BALDUR_MORE_RUNS; i++) {
		const R r = baldur_more_runs[i];
		CHECK(r.end <= 1ull << 32 && r.base % (2u << 20) == 0 && r.end % (2u << 20) == 0 && baldur_range_covered(r, linux_uses, 4));
		for (size_t n = 0; n < sizeof reserved / sizeof reserved[0]; n++) CHECK(!baldur_range_overlaps(r, reserved[n]));
		for (size_t n = 0; n < 4; n++) CHECK(!baldur_range_overlaps(r, ours[n]));
		CHECK(judge(r, now, 1, linux_uses, 4).state == BALDUR_RUN_FREE);
		mib += baldur_range_mib(r);
	}
	CHECK(mib == 44 + 102 + 342 + 314);
	/* none of the reservations could be taken by a wrong run */
	for (size_t n = 0; n < sizeof reserved / sizeof reserved[0]; n++) CHECK(judge(reserved[n], now, 1, (R[]){ { 0, ~0ull } }, 1).state == BALDUR_RUN_OWNED);
	for (size_t n = 0; n < 4; n++) CHECK(judge(ours[n], now, 1, (R[]){ { 0, ~0ull } }, 1).state == BALDUR_RUN_OWNED);
}

static void word(void)
{
	static const struct { uint32_t word; bool high, low; } want[] = { { 0, false, false }, { 1, false, false }, { 2, false, true }, { 3, true, true },
	    { 4, false, false }, { ~0u, false, false } };
	for (size_t i = 0; i < sizeof want / sizeof want[0]; i++) {
		CHECK(baldur_run_wanted(want[i].word, 0) == want[i].high && baldur_run_wanted(want[i].word, 1) == want[i].low);
		CHECK(!baldur_run_wanted(want[i].word, BALDUR_MORE_RUNS));
	}
	for (uint32_t w = 0; w < 8; w++) for (unsigned i = 0; i < BALDUR_MORE_RUNS + 2; i++) {
		const bool low = i >= BALDUR_MORE_LOW && i < BALDUR_MORE_RUNS;
		CHECK(baldur_run_tested(w, i) == (low ? w == 4 || w == 5 : i < BALDUR_MORE_LOW && w >= 1 && w <= 3));
		CHECK(!baldur_run_wanted(w, i) || baldur_run_tested(w, i));                             /* nothing is given without its test */
		if (low) CHECK(baldur_run_wanted(w, i) == (w == 4));
	}
}

int main(void)
{
	ranges();
	covered();
	tablet();
	below();
	word();
	printf("all passed\n");
	return 0;
}
