# trydriver

One program takes another copy of the Metal driver than macOS does, so a new driver runs on the tablet without a new image. The desktop keeps the image's.

    NM_TRY=1 bash tools/build-nm-bundle.sh COMMIT        (in the port's folder: the tree as it is, about 30 s, into work/nm213/out-try)
    DYLD_INSERT_LIBRARIES=trydriver.dylib TRYDRIVER=/path/NMAdrenoMetal.bundle PROGRAM

An empty file `NativeAdrenoMetal.publish` has to lie beside the bundle, or the copy says nothing and gives no device. `tools/live/trydriver.sh 'COMMANDS'`
does both on the tablet; `'BOTH: COMMANDS'` runs them with the image's driver first.

    xcrun clang -fobjc-arc -arch arm64e -arch arm64 -dynamiclib -mmacosx-version-min=26.0 -framework Foundation trydriver.m -o trydriver.dylib
    codesign -s - -f trydriver.dylib
