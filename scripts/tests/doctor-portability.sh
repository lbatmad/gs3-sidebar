#!/usr/bin/env bash
set -eu
root="$(mktemp -d -t gs3doctor)"
trap 'rm -rf "$root"' EXIT
repo="$root/repo"; skill="$root/skill"; tools="$root/tools"; target="$root/target"
mkdir -p "$repo/gs3/hud/src/sources" "$repo/gs3/bin" "$skill/scripts" "$skill/references" "$tools" "$target/release"
cp skills/gs3-sidebar/scripts/doctor.sh "$skill/scripts/doctor.sh"
# Baseline sources: every approved exception line is written at its exact real line number, so the
# pinned patterns and their exact counts are exercised the way they are in the tree. Everything in
# between is padding that matches no guard.
fill(){ # <path> <lineno=text>... — pairs must arrive in increasing line order: an out-of-order
  # pair would otherwise silently write its line at the wrong number, so it aborts loudly.
  local path="$1"; shift
  local n=1 pair num text
  : > "$path"
  for pair in "$@"; do
    num="${pair%%=*}"; text="${pair#*=}"
    [ "$num" -ge "$n" ] || { printf 'fill: %s: line %s is not after line %s\n' "$path" "$num" "$((n-1))" >&2; exit 1; }
    while [ "$n" -lt "$num" ]; do printf '// pad\n' >> "$path"; n=$((n+1)); done
    printf '%s\n' "$text" >> "$path"
    n=$((n+1))
  done
}
printf '#!/bin/bash\n' > "$repo/gs3/bin/gs3"
printf '' > "$repo/gs3/hud/src/core.rs"
fill "$repo/gs3/hud/src/ui.rs" \
  '1=fn demo_card(s:&State,w:usize)->Card{' \
  '2=    let mut c=Card::new("x", vec![seg("Title", tone)]);' \
  '3=}' \
  '4=fn state_card(s:&State,w:usize)->Option<Card>{' \
  '5=    let mut c = Card::new("c", mark("Cond", tone));' \
  '6=}' \
  '377=        if let Ok(mut log) = std::fs::OpenOptions::new().create(true).append(true).open(path) {'
printf '## Title\n## ⌁ Cond\n' > "$skill/references/cards.md"
printf 'fs::write(&tmp, body).and_then(|_| fs::rename(&tmp, path))\n' > "$repo/gs3/hud/src/config.rs"
fill "$repo/gs3/hud/src/sources.rs" \
  '20=    let mut child=Command::new(program).args(args).current_dir(cwd).env("GIT_OPTIONAL_LOCKS","0").stdout(Stdio::piped()).stderr(Stdio::piped()).spawn()?;' \
  '105=    let mut child=Command::new("git").args(args).current_dir(cwd).env("GIT_LITERAL_PATHSPECS","1").stdout(Stdio::piped()).stderr(Stdio::piped()).spawn().map_err(|e|e.to_string())?;' \
  '112=        thread::sleep(Duration::from_millis(20));' \
  '319=    let _ = fs::remove_file(&hud_socket);' \
  '345=                    if open.as_ref().is_some_and(|(up, _)| *up == hash) { let _ = fs::write(&path, text); continue }' \
  '348=                    if fs::write(&path, text).is_err() { continue }' \
  '351=                    let spawned = std::process::Command::new(bin).args(args).arg(&path).spawn();' \
  '358=                    if open.as_ref().is_some_and(|(up, _)| *up == key) { let _ = fs::write(&path, text); continue }' \
  '361=                    if fs::write(&path, text).is_err() { continue }' \
  '366=                    let spawned = std::process::Command::new(bin).args(args).arg(&path).spawn();' \
  '376=                        .arg("--image").arg(&file).spawn();' \
  '612=        ("pane.focus",json!({"pane_id":id})),' \
  '613=        ("pane.send_keys",json!({"pane_id":id,"keys":["f9"]})),' \
  '620=        ("pane.focus",json!({"pane_id":id})),' \
  '621=        ("pane.send_text",json!({"pane_id":id,"text":"/gentle:profiles"})),' \
  '622=        ("pane.send_keys",json!({"pane_id":id,"keys":["Enter"]})),' \
  '760=        let _=fs::remove_file(&socket);'
fill "$repo/gs3/hud/src/sources/media.rs" \
  '28=    if let Ok(mut file) = std::fs::OpenOptions::new().create(true).append(true).open(path) {' \
  '216=    let mut child = Command::new("osascript").args(["-l", "JavaScript", "-e", script]).stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null()).spawn().ok()?;' \
  '461=        let _ = std::fs::remove_file(&sock);' \
  '468=            .spawn().ok()?;' \
  '472=            thread::sleep(Duration::from_millis(100));'
fill "$repo/gs3/hud/src/sources/spotify.rs" \
  '90=    let mut file = std::os::unix::fs::OpenOptionsExt::mode(fs::OpenOptions::new().write(true).create_new(true), 0o600)' \
  '97=    written.and_then(|_| fs::rename(&tmp, path).map_err(|e| e.to_string())).map_err(|e| {' \
  '98=        let _ = fs::remove_file(&tmp);' \
  '232=        .spawn()' \
  '280=            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock || e.kind() == std::io::ErrorKind::Interrupted => thread::sleep(Duration::from_millis(100)),' \
  '334=        .args(["--silent", "--show-error", "--max-time", "20", "--url", url, "--header", &format!("Authorization: Bearer {token}")])' \
  '351=    cmd.args(["--silent", "--show-error", "--max-time", "20", "--request", method, "--url", url, "--header", &format!("Authorization: Bearer {token}"), "--write-out", "\n%{http_code}"]);' \
  '687=    use std::os::unix::{fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt}, process::CommandExt};' \
  '704=    fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(&input).ok()?;' \
  '706=        fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(&output).ok()?;' \
  '719=    let _ = fs::remove_file(&input);' \
  '720=    let _ = fs::remove_file(&output);' \
  '770=    let mut child = Command::new(tool).args(librespot_args(&cache, cached)).stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null()).spawn().map_err(|e| format!("librespot: {e}"))?;' \
  '811=                match discover_with(|| api(&format!("{API}/me/player/devices"), file), || thread::sleep(POLL)) {'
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
# An exception is a line, never a category: any allowed-category line the approved patterns do not pin
# must still fail. Every case mutates one baseline source and restores it byte-exactly afterwards.
quick(){ set +e; PATH="$tools:$PATH" GS3_REPO="$repo" CARGO_TARGET_DIR="$target" bash "$skill/scripts/doctor.sh" --quick > "$root/out" 2> "$root/err"; rc=$?; set -e; }
case_begin(){ cp "$1" "$root/case.bak"; case_file="$1"; }
case_expect(){ # <what> <expected diagnostic substring>...
  local what="$1"; shift; local g
  quick
  for g in "$@"; do grep -qF -- "$g" "$root/out" || { cp "$root/case.bak" "$case_file"; fail "$what: missing '$g'"; }; done
  [ "$rc" = 1 ] || { cp "$root/case.bak" "$case_file"; fail "$what: doctor exit $rc"; }
  [ ! -s "$root/err" ] || { cp "$root/case.bak" "$case_file"; fail "$what: stderr"; }
  cp "$root/case.bak" "$case_file"
  cmp -s "$root/case.bak" "$case_file" || fail "$what: restore left the fixture changed"
}
narrow(){ # <what> <file> <added line> <expected diagnostic>
  case_begin "$2"
  printf '%s\n' "$3" >> "$2"
  case_expect "$1" "$4"
}
# A clean fixture must pass: every approved baseline line is pinned, padded BSD wc counts still mean
# exactly one.
rm "$repo/gs3/hud/src/unsafe.rs"
quick
[ "$rc" = 0 ] || fail "clean fixture exit $rc"
[ ! -s "$root/err" ] || fail 'clean fixture stderr'
grep -qF 'doctor: OK' "$root/out" || fail 'clean fixture not approved'
# --pins: guard/pin validation only, with no cargo invocation at all (R1-002/R1-003).
set +e
PATH="$tools:$PATH" GS3_REPO="$repo" CARGO_TARGET_DIR="$target" CARGO_LOG="$root/pins-cargo.log" bash "$skill/scripts/doctor.sh" --pins > "$root/out" 2> "$root/err"
rc=$?
set -e
[ "$rc" = 0 ] || fail "--pins exit $rc"
[ ! -s "$root/err" ] || fail '--pins stderr'
[ ! -e "$root/pins-cargo.log" ] || fail '--pins must not invoke cargo'
grep -qF 'PASS  read-only guard' "$root/out" || fail '--pins read-only guard'
grep -qF 'PASS  secret guard' "$root/out" || fail '--pins secret guard'
grep -qF 'PASS  no polling sleeps' "$root/out" || fail '--pins sleep guard'
grep -qF 'doctor: OK (pins only)' "$root/out" || fail '--pins approval'
# R3-002: a relative CARGO_TARGET_DIR is interpreted by Cargo from the HUD directory; the doctor
# must resolve BIN the same way, or a successful build renders a stale or missing binary.
mkdir -p "$repo/gs3/hud/reltarget/release"
printf '#!/bin/bash\nprintf "Title\\n"\n' > "$repo/gs3/hud/reltarget/release/gs3-hud"
chmod +x "$repo/gs3/hud/reltarget/release/gs3-hud"
set +e
PATH="$tools:$PATH" GS3_REPO="$repo" CARGO_TARGET_DIR=reltarget CARGO_LOG="$root/rel.log" GS3_PROFILE_SOCKET_DIR=poison bash "$skill/scripts/doctor.sh" > "$root/out" 2> "$root/err"
rc=$?
set -e
[ "$rc" = 0 ] || fail "relative target exit $rc"
[ ! -s "$root/err" ] || fail 'relative target stderr'
grep -qF "test --release|unset|$repo/gs3/hud/reltarget" "$root/rel.log" || fail 'relative target: cargo env not resolved against the HUD directory'
grep -qF "build --release|poison|$repo/gs3/hud/reltarget" "$root/rel.log" || fail 'relative target: build env'
grep -qF 'PASS  --once render:' "$root/out" || fail 'relative target: BIN not resolved against the HUD directory'
! grep -qF 'WARN  binary not built' "$root/out" || fail 'relative target: binary not found'
grep -qF 'doctor: OK' "$root/out" || fail 'relative target approval'
narrow 'unpinned write' "$repo/gs3/hud/src/sources.rs" 'fs::write("fresh", x);' 'FAIL  read-only guard'
narrow 'unpinned spawn' "$repo/gs3/hud/src/sources.rs" 'let _ = Command::new("sh").spawn();' 'unexpected process spawn:'
narrow 'unpinned bearer token' "$repo/gs3/hud/src/sources/spotify.rs" 'let _ = "Authorization: Bearer {token}";' 'FAIL  secret guard'
narrow 'unpinned sleep' "$repo/gs3/hud/src/sources/spotify.rs" 'thread::sleep(Duration::from_millis(20));' 'FAIL  sleep outside reconnect backoff'
narrow 'third pane.focus request' "$repo/gs3/hud/src/sources.rs" '        ("pane.focus",json!({"pane_id":id})),' 'pane.focus: expected exactly 2 fixed request, found 3'
# R3-003: a drifted pin reports under its own guard's message. A shifted sources.rs drifts the
# read-only and spawn pins: the pin failures land under the read-only guard and the unpinned
# survivors under the spawn guard — never silently filtered.
case_begin "$repo/gs3/hud/src/sources.rs"
awk 'BEGIN{print "// moved"}1' "$root/case.bak" > "$repo/gs3/hud/src/sources.rs"
case_expect 'moved read-only and spawn pins' \
  'FAIL  read-only guard: write/control API in production code' \
  'sources.rs own-socket cleanup: expected exactly 2 approved line(s), found 0' \
  'sources.rs git snapshot spawn: expected exactly 1 approved line(s), found 0' \
  'unexpected process spawn:'
# A shifted media.rs drifts the sleep pin: its own drifted message plus the unpinned sleep.
case_begin "$repo/gs3/hud/src/sources/media.rs"
awk 'BEGIN{print "// moved"}1' "$root/case.bak" > "$repo/gs3/hud/src/sources/media.rs"
case_expect 'moved sleep pin' \
  'FAIL  sleep guard exception drifted' \
  'media.rs socket connect retry 100 ms: expected exactly 1 approved line(s), found 0' \
  'FAIL  sleep outside reconnect backoff (polling?)'
# A shifted spotify.rs drifts the secret pin: its own drifted message plus the unpinned bearer lines.
case_begin "$repo/gs3/hud/src/sources/spotify.rs"
awk 'BEGIN{print "// moved"}1' "$root/case.bak" > "$repo/gs3/hud/src/sources/spotify.rs"
case_expect 'moved secret pin' \
  'spotify.rs bearer token in curl argv: expected exactly 2 approved line(s), found 0' \
  'FAIL  secret guard: secret-bearing names in production code' \
  'FAIL  secret guard exception drifted'
# R3-006: a byte-identical copy of a pinned spawn line at a NEW line number is not the pinned
# line (the file:line prefix differs), so it must surface as an unpinned spawn, not ride the pin.
case_begin "$repo/gs3/hud/src/sources.rs"
printf '%s\n' '                    let spawned = std::process::Command::new(bin).args(args).arg(&path).spawn();' >> "$repo/gs3/hud/src/sources.rs"
case_expect 'duplicate pinned line copy' 'unexpected process spawn:'
# R3-006: a two-count pin that lost one of its lines reports the combined count it found.
case_begin "$repo/gs3/hud/src/sources.rs"
awk '{ if (index($0, "up == key") > 0) print "// one pinned rewrite line removed"; else print }' "$root/case.bak" > "$repo/gs3/hud/src/sources.rs"
case_expect 'half of a two-count pin' 'sources.rs preview cache rewrite of the shown text: expected exactly 2 approved line(s), found 1'
# R3-005: the fixture must still be pristine after every case — a restore that silently left a
# mutation behind fails here instead of ending the suite in PASS.
quick
[ "$rc" = 0 ] || fail "fixture corrupted after the cases: doctor exit $rc"
[ ! -s "$root/err" ] || fail 'post-case clean stderr'
grep -qF 'doctor: OK' "$root/out" || fail 'fixture corrupted after the cases'
# R1-002/R1-003: the pins must also hold against the REAL gs3 sources. The fabricated fixture
# proves the mechanism; this run proves the current tree, so a pin that drifted from the real
# sources fails this suite loudly instead of surfacing only in a human doctor run.
real_repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
set +e
GS3_REPO="$real_repo" bash "$skill/scripts/doctor.sh" --pins > "$root/out" 2> "$root/err"
rc=$?
set -e
[ "$rc" = 0 ] || fail "real-tree pins drifted: doctor --pins exit $rc"
[ ! -s "$root/err" ] || fail 'real-tree stderr'
grep -qF 'PASS  read-only guard' "$root/out" || fail 'real-tree read-only guard'
grep -qF 'PASS  secret guard' "$root/out" || fail 'real-tree secret guard'
grep -qF 'PASS  no polling sleeps' "$root/out" || fail 'real-tree sleep guard'
grep -qF 'doctor: OK (pins only)' "$root/out" || fail 'real-tree pins approval'
printf 'PASS doctor portability and guard diagnostics\n'
