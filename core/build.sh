#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/.cargo/bin:$PATH"
if [[ ${1:-} == android ]]; then
  ndk="${ANDROID_NDK_HOME:-$HOME/Library/Android/sdk/ndk/28.2.13676358}"
  bin="$ndk/toolchains/llvm/prebuilt/darwin-x86_64/bin"
  for pair in aarch64-linux-android:arm64-v8a x86_64-linux-android:x86_64 armv7-linux-androideabi:armeabi-v7a i686-linux-android:x86; do
    target=${pair%:*}
    abi=${pair#*:}
    triple=${target/armv7-/armv7a-}
    key=${target//-/_}
    export "CC_$key=$bin/${triple}26-clang" "AR_$key=$bin/llvm-ar"
    export "CARGO_TARGET_$(echo "$key"|tr a-z A-Z)_LINKER=$bin/${triple}26-clang"
    cargo build --lib --release --target "$target"
    mkdir -p target/android/"$abi"
    "$bin/llvm-strip" -o target/android/"$abi/libinkcore.so" "target/$target/release/libinkcore.so"
  done
else
  export MACOSX_DEPLOYMENT_TARGET=14.0
  cargo build --lib --release
  cargo build --bin bindgen --features bindings
  mkdir -p target/generated
  target/debug/bindgen generate --library target/release/libinkcore.dylib --language swift --language kotlin --out-dir target/generated --no-format
  mv -f target/generated/inkcoreFFI.modulemap target/generated/module.modulemap
fi
if [[ ${1:-} != android ]]; then
  cp target/generated/inkcore.swift ../clients/macos/Sources/Inkblot/InkcoreGenerated.swift
fi
