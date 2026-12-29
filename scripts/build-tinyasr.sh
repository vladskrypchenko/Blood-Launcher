#!/bin/zsh
# Rebuilds src/tinyasr from its pinned source. Needs Rust. The result is kept in the repository, so building the app doesn't.
# The models are pinned to the same revision in src/speech.m: change both together.
set -e
cd "$(dirname "$0")/.."
revision=ded454fb883c967cbb970a866170ada4b7f85fc9
work=$(mktemp -d)
trap 'rm -rf $work' EXIT
command -v cargo >/dev/null || path+=($HOME/.rustup/toolchains/stable-aarch64-apple-darwin/bin $HOME/.cargo/bin)
git -C $work init -q
git -C $work fetch -q --depth 1 https://github.com/dkaraush/tinyasr $revision
git -C $work checkout -q FETCH_HEAD
# 15.0 is what Blood links for. The remapping keeps this Mac's folders out of the library.
MACOSX_DEPLOYMENT_TARGET=15.0 RUSTFLAGS="--remap-path-prefix=$work=tinyasr --remap-path-prefix=$HOME=home" \
  cargo build --quiet --release --features c-api --manifest-path $work/Cargo.toml --target aarch64-apple-darwin
cp $work/target/aarch64-apple-darwin/release/libtinyasr.a $work/include/tinyasr.h $work/LICENSE src/tinyasr/
# Nine tenths of the file is debug information.
strip -S -x src/tinyasr/libtinyasr.a
echo $revision > src/tinyasr/REVISION
ls -l src/tinyasr/libtinyasr.a
