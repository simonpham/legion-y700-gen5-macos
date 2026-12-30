# cornertest

Corners stored as whole numbers (`ushort2`, `GL_SHORT`, ...) and read by the shader as `float`, `half`, `int` or `uint`. Old OpenGL programs draw their
letters that way; when the chip hands the shader whole numbers, the text is invisible (NativeMetal's pull request 110, WPS Office).

19 cases on a Mac, 23 on the tablet (its driver also takes `uint2` as `float2`). 30 December 2026: 0 wrong on both. Our driver has the conversion since
patch nm213/0015.

    xcrun clang++ -std=c++20 -O1 -fobjc-arc -arch arm64e -arch arm64 -mmacosx-version-min=26.0 -Wno-deprecated-declarations \
      -framework Foundation -framework Metal -framework OpenGL cornertest.mm -o cornertest && codesign -s - -f cornertest
