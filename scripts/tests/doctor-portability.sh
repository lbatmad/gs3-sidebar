#!/usr/bin/env bash
set -eu
root="$(mktemp -d -t gs3doctor)"
trap 'rm -rf "$root"' EXIT
repo="$root/repo"; skill="$root/skill"; tools="$root/tools"; target="$root/target"
mkdir -p "$repo/gs3/hud/src/sources" "$repo/gs3/bin" "$skill/scripts" "$skill/references" "$tools" "$target/release"
cp skills/gs3-sidebar/scripts/doctor.sh "$skill/scripts/doctor.sh"
printf '#!/bin/bash\n' > "$repo/gs3/bin/gs3"
printf '' > "$repo/gs3/hud/src/core.rs"
printf 'fn demo_card(s:&State,w:usize)->Card{\n    let mut c=Card::new("x", vec![seg("Title", tone)]);\n}\nfn state_card(s:&State,w:usize)->Option<Card>{\n    let mut c = Card::new("c", mark("Cond", tone));\n}\n' > "$repo/gs3/hud/src/ui.rs"
printf '## Title\n## ⌁ Cond\n' > "$skill/references/cards.md"
printf 'fs::write(&tmp, body).and_then(|_| fs::rename(&tmp, path))\n' > "$repo/gs3/hud/src/config.rs"
printf '("pane.focus",json!({"pane_id":id})),\n("pane.send_keys",json!({"pane_id":id,"keys":["f9"]})),\n' > "$repo/gs3/hud/src/sources.rs"
printf 'x // voice-token-save\nx // voice-token-rename\nx // voice-gear-spawn\n' > "$repo/gs3/hud/src/sources/voice.rs"
printf 'x // screenshot-spawn\n' > "$repo/gs3/hud/src/sources/screenshot.rs"
for n in $(seq 1 15); do printf 'fs::write("unsafe%s", x); // apiKey secret%s\n' "$n" "$n"; done > "$repo/gs3/hud/src/unsafe.rs"
printf 'x.spawn()\nthread::sleep(x)\n' >> "$repo/gs3/hud/src/unsafe.rs"
cp "$repo/gs3/hud/src/unsafe.rs" "$root/before"
printf '#!/bin/bash\nprintf "%%s|%%s|%%s\\n" "$*" "${GS3_PROFILE_SOCKET_DIR-unset}" "$CARGO_TARGET_DIR" >> "$CARGO_LOG"\nif [ "$1" = test ]; then echo "test result: ok. 1 passed; 0 failed"; fi\n' > "$tools/cargo"
printf '#!/bin/bash\nprintf "Title\\n"\n' > "$target/release/gs3-hud"
printf '#!/bin/bash\nexit 0\n' > "$tools/git"
chmod +x "$tools/git"
chmod +x "$tools/cargo" "$target/release/gs3-hud"
set +e
PATH="$tools:$PATH" GS3_REPO="$repo" CARGO_TARGET_DIR="$target" CARGO_LOG="$root/cargo.log" GS3_PROFILE_SOCKET_DIR=poison bash "$skill/scripts/doctor.sh" > "$root/out" 2> "$root/err"
rc=$?
set -e
fail() { printf 'FAIL %s\n' "$*"; printf '%s\n' '--- stdout ---'; < "$root/out" awk '{print}'; printf '%s\n' '--- stderr ---'; < "$root/err" awk '{print}'; exit 1; }
[ "$rc" = 1 ] || fail "doctor exit $rc"
[ ! -s "$root/err" ] || fail 'unexpected stderr'
cmp -s "$root/before" "$repo/gs3/hud/src/unsafe.rs" || fail 'unsafe fixture changed'
grep -qF "test --release|unset|$target" "$root/cargo.log" || fail 'cargo test environment'
grep -qF "build --release|poison|$target" "$root/cargo.log" || fail 'cargo build environment'
grep -qF 'PASS  --once render:' "$root/out" || fail 'custom target binary not used'
grep -qF 'PASS  card catalog in sync' "$root/out" || fail 'portable card headings'
grep -qF 'FAIL  read-only guard' "$root/out" || fail 'write/spawn guard'
grep -qF 'unexpected process spawn:' "$root/out" || fail 'spawn missing'
grep -qF 'FAIL  secret guard' "$root/out" || fail 'secret guard'
grep -qF 'FAIL  sleep outside reconnect backoff' "$root/out" || fail 'sleep guard'
[ "$(grep -c 'unsafe15' "$root/out")" = 2 ] || fail 'diagnostics truncated'
# Cards: a `Card` fn always renders, an `Option<Card>` fn may legitimately be absent.
grep -qF 'PASS  --once shows every unconditional card' "$root/out" || fail 'unconditional card render check'
grep -qF 'WARN  conditional cards not in the empty-state render: ⌁ Cond' "$root/out" || fail 'conditional card warning'
[ "$(grep -c 'WARN  conditional cards not in the empty-state render:' "$root/out")" = 1 ] || fail 'one WARN per absent conditional set'
! grep -q 'FAIL  --once missing cards' "$root/out" || fail 'conditional absence reported as FAIL'
# An unconditional card that does not render is still a failure: the guard must bite.
printf '#!/bin/bash\nprintf "sin tarjetas\\n"\n' > "$target/release/gs3-hud"
chmod +x "$target/release/gs3-hud"
set +e
PATH="$tools:$PATH" GS3_REPO="$repo" CARGO_TARGET_DIR="$target" bash "$skill/scripts/doctor.sh" --quick > "$root/out" 2> "$root/err"
rc=$?
set -e
[ "$rc" = 1 ] || fail "hidden unconditional card exit $rc"
[ ! -s "$root/err" ] || fail 'hidden unconditional card stderr'
grep -qF 'FAIL  --once missing cards: Title' "$root/out" || fail 'hidden unconditional card not diagnosed'
printf '#!/bin/bash\nprintf "Title\\n"\n' > "$target/release/gs3-hud"
chmod +x "$target/release/gs3-hud"
# A newly introduced write must also be diagnosed without modifying it.
printf 'fs::write("fresh", x);\n' > "$repo/gs3/hud/src/unsafe.rs"
cp "$repo/gs3/hud/src/unsafe.rs" "$root/before"
set +e
PATH="$tools:$PATH" GS3_REPO="$repo" CARGO_TARGET_DIR="$target" bash "$skill/scripts/doctor.sh" --quick > "$root/out" 2> "$root/err"
rc=$?
set -e
[ "$rc" = 1 ] || fail "fresh write exit $rc"
[ ! -s "$root/err" ] || fail 'fresh write stderr'
grep -qF 'fs::write("fresh", x)' "$root/out" || fail 'fresh write not diagnosed'
cmp -s "$root/before" "$repo/gs3/hud/src/unsafe.rs" || fail 'fresh unsafe fixture changed'
# A clean fixture must pass too: padded BSD wc counts still mean exactly one.
rm "$repo/gs3/hud/src/unsafe.rs"
set +e
PATH="$tools:$PATH" GS3_REPO="$repo" CARGO_TARGET_DIR="$target" bash "$skill/scripts/doctor.sh" --quick > "$root/out" 2> "$root/err"
rc=$?
set -e
[ "$rc" = 0 ] || fail "clean fixture exit $rc"
[ ! -s "$root/err" ] || fail 'clean fixture stderr'
grep -qF 'doctor: OK' "$root/out" || fail 'clean fixture not approved'
printf 'PASS doctor portability and guard diagnostics\n'
