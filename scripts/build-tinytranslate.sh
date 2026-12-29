#!/bin/zsh
# Rebuilds src/tinytranslate from its pinned source, and src/packs.blood, the list of its models. Needs Rust.
# The results are kept in the repository, so building the app doesn't.
set -e
cd "$(dirname "$0")/.."
revision=7a5531ca12c0712394664dd7dc9f94d888c9a6c5
work=$(mktemp -d)
trap 'rm -rf $work' EXIT
command -v cargo >/dev/null || path+=($HOME/.rustup/toolchains/stable-aarch64-apple-darwin/bin $HOME/.cargo/bin)
git -C $work init -q
git -C $work remote add origin https://github.com/dkaraush/tinytranslate
# The models are more than a gigabyte. Only their names in git are needed here.
git -C $work fetch -q --depth 1 --filter=blob:none origin $revision
git -C $work sparse-checkout set --no-cone '/*' '!/models/' '!/web/'
git -C $work checkout -q FETCH_HEAD
# 15.0 is what Blood links for. The remapping keeps this Mac's folders out of the library.
MACOSX_DEPLOYMENT_TARGET=15.0 RUSTFLAGS="--remap-path-prefix=$work=tinytranslate --remap-path-prefix=$HOME=home" \
  cargo build --quiet --release --features c-api --manifest-path $work/Cargo.toml --target aarch64-apple-darwin
mkdir -p src/tinytranslate
cp $work/target/aarch64-apple-darwin/release/libtinytranslate.a $work/include/tinytranslate.h $work/LICENSE src/tinytranslate/
# Most of the file is debug information.
strip -S -x src/tinytranslate/libtinytranslate.a
echo $revision > src/tinytranslate/REVISION
git -C $work ls-tree FETCH_HEAD models/ | grep '\.ttpack\.gz$' | awk -v revision=$revision '
  { name = $4; sub("models/", "", name); sub(".ttpack.gz", "", name); sum[name] = $3; if (name !~ /_/ && name != "core") codes[++n] = name }
  END {
    print "/// The models of TinyTranslate, as scripts/build-tinytranslate.sh found them. Don'\''t change this by hand."
    print "namespace blouncher\n"
    print "const PACKS_FROM: str = \"" revision "\""
    print "const CORE_SUM: str = \"" sum["core"] "\"\n"
    print "/// The files of a language by their names in git: its words, and what reads and what writes it."
    print "struct Pack { code: str, words: str, reads: str, writes: str }\n"
    print "const PACKS: [Pack; " n "] = ["
    for (i = 1; i <= n; i++) print "    Pack { code: \"" codes[i] "\", words: \"" sum[codes[i]] "\", reads: \"" sum[codes[i] "_in"] "\", writes: \"" sum[codes[i] "_out"] "\" }"
    print "]"
  }' > src/packs.blood
ls -l src/tinytranslate/libtinytranslate.a
