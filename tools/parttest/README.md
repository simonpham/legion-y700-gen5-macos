# parttest

Is a parallel render pass (`MTLParallelRenderCommandEncoder`) what its parts say? Several threads record the parts of one pass, end them in another order
than they were made, and the picture has to be that of the same parts as passes of their own. 20 kinds: order, defaults, depth and stencil, four samples,
three pictures, indirect draws, tables with addresses, framebuffer fetch, counting.

30 December 2026: 0 of 20 wrong on an M1 Pro, with our driver before patch 0074 (one thread replayed everything) and with it (every part is recorded by its
own thread), and with `NATIVE_METAL_DISABLE_PARALLEL=1`.

    xcrun clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -arch arm64 -mmacosx-version-min=26.0 -framework Foundation -framework Metal -framework IOSurface \
      parttest.mm -o parttest && codesign -s - -f parttest
