# threadtest

Several threads of one program draw at the same time, as big game engines do: `threadtest [SECONDS [queues|one|parallel THREADS [DRAWS]]]`. Every eighth
round is compared with the same work from one thread. Draws a second, 30 December 2026, GPU at 902 MHz, all pictures right:

| | patches up to 0072 | with 0073 and 0074 |
|---|---|---|
| 400 draws a pass, one queue, 1 / 4 threads | 301,050 / 543,085 | 297,602 / 606,821 |
| 400 draws, parallel pass, 1 / 4 threads | 290,000 / 157,000 | 309,000 / 267,000 |
| 4,000 draws, one queue, 1 / 4 threads | 167,802 / 214,002 | 383,084 / 463,142 |
| 4,000 draws, parallel pass, 1 / 4 threads | 158,000 / 149,000 | 406,000 / 414,000 |

    xcrun clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -arch arm64 -mmacosx-version-min=26.0 -framework Foundation -framework Metal threadtest.mm -o threadtest
    codesign -s - -f threadtest
