#!/usr/bin/env bash
# gs3-sidebar doctor: one command that proves a sidecar change is safe.
# Usage: doctor.sh [--quick|--pins]   (--quick skips cargo test/build; --pins runs only the
#        pinned-exception/guard checks, proving the pins against the sources without cargo)
# Env:   GS3_REPO (default: repo that owns this skill)
set -uo pipefail
S="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
REPO="${GS3_REPO:-$(cd "$S/../.." && pwd)}"
HUD="$REPO/gs3/hud"; CORE="$HUD/src/core.rs"; UI="$HUD/src/ui.rs"; CARDS="$S/references/cards.md"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$REPO/target}"
# A relative CARGO_TARGET_DIR is resolved against Cargo's working directory (the HUD crate), not
# the doctor's invocation directory, so the build output and BIN below can never disagree.
case "$CARGO_TARGET_DIR" in /*) ;; *) export CARGO_TARGET_DIR="$HUD/$CARGO_TARGET_DIR";; esac
BIN="$CARGO_TARGET_DIR/release/gs3-hud"
fails=0; pass(){ printf 'PASS  %s\n' "$*"; }; fail(){ printf 'FAIL  %s\n' "$*"; fails=$((fails+1)); }; warn(){ printf 'WARN  %s\n' "$*"; }
[ -f "$CORE" ] || { echo "FAIL  crate not found at $HUD (set GS3_REPO)"; exit 1; }

case "${1:-}" in
  --quick|--pins) ;;
  *)
  out="$(cd "$HUD" && env -u GS3_PROFILE_SOCKET_DIR cargo test --release 2>&1)"; sum="$(grep -E '^test result' <<<"$out" | tail -1)"
  if grep -q 'test result: ok' <<<"$sum"; then pass "cargo test: ${sum#test result: }"; else fail "cargo test"; grep -E 'panicked|^error|FAILED|-->' <<<"$out" | head -20; fi
  warns="$(grep -c '^warning' <<<"$out")"; [ "$warns" = 0 ] || warn "$warns compiler warnings"
  if (cd "$HUD" && cargo build --release >/dev/null 2>&1); then pass "cargo build --release"; else fail "cargo build --release"; fi
  ;;
esac
bash -n "$REPO/gs3/bin/gs3" && pass "launcher syntax" || fail "launcher syntax (bash -n gs3/bin/gs3)"

# Production code only (tests may write temp files).
prod="$(for f in $(find "$HUD/src" -name '*.rs' | sort); do awk '/#\[cfg\(test\)\]/{exit}{print FILENAME":"FNR": "$0}' "$f"; done)"
# Baseline exceptions: one human decision per finding (L24). Each pins an exact current file:line
# pattern and its exact count, so the exception covers that line and nothing else: an operation that
# moves no longer matches, and a pin whose count changed reports itself as a failure instead of
# quietly covering whatever took its place. `filter_pins` drops only those exact lines.
PINS=""; pinfail=""; secfail=""; pollfail=""
pin(){ # <failure bucket> <what> <file:line pattern> <expected count>
  # Each pin names the guard bucket its drift must be reported under (pinfail: read-only/spawn,
  # secfail: secret, pollfail: sleep), so a drifted pin is never attributed to another guard.
  local dest="$1" what="$2" pat="$3" want="$4" got lines msg
  lines="$(grep -E -- "$pat" <<<"$prod")"; got="$(grep -c . <<<"$lines")"
  PINS+="$lines"$'\n'
  [ "$got" -eq "$want" ] && return 0
  msg="$what: expected exactly $want approved line(s), found $got"
  if [ -n "${!dest}" ]; then printf -v "$dest" '%s\n%s' "${!dest}" "$msg"; else printf -v "$dest" '%s' "$msg"; fi
}
filter_pins(){ # stdin minus the exact lines pinned above
  local line
  while IFS= read -r line; do
    [ -z "$line" ] && continue
    grep -qxF -- "$line" <<<"$PINS" || printf '%s\n' "$line"
  done
}
# Read-only guard, approved baseline: the HUD's own runtime files.
pin pinfail 'sources.rs own-socket cleanup' '/src/sources\.rs:(319: +let _ = fs::remove_file\(&hud_socket\);|760: +let _=fs::remove_file\(&socket\);)$' 2
pin pinfail 'sources.rs preview cache rewrite of the shown text' '/src/sources\.rs:3(45|58): +if open\.as_ref\(\)\.is_some_and.*let _ = fs::write\(&path, text\); continue \}$' 2
pin pinfail 'sources.rs preview cache write' '/src/sources\.rs:3(48|61): +if fs::write\(&path, text\)\.is_err\(\) \{ continue \}$' 2
pin pinfail 'media.rs media log' '/src/sources/media\.rs:28: +if let Ok\(mut file\) = std::fs::OpenOptions::new\(\)\.create\(true\)\.append\(true\)\.open\(path\) \{$' 1
pin pinfail 'media.rs own-socket cleanup' '/src/sources/media\.rs:461: +let _ = std::fs::remove_file\(&sock\);$' 1
pin pinfail 'spotify.rs credentials file 0600 create' '/src/sources/spotify\.rs:90: +let mut file = std::os::unix::fs::OpenOptionsExt::mode\(fs::OpenOptions::new\(\)\.write\(true\)\.create_new\(true\), 0o600\)$' 1
pin pinfail 'spotify.rs credentials file rename and cleanup' '/src/sources/spotify\.rs:9(7|8): +(written\.and_then\(.*fs::rename\(&tmp, path\)|let _ = fs::remove_file\(&tmp\);)' 2
pin pinfail 'spotify.rs unix open-options import (no operation)' '/src/sources/spotify\.rs:687: +use std::os::unix::.fs::.DirBuilderExt, OpenOptionsExt' 1
pin pinfail 'spotify.rs fifo/input guard files 0600' '/src/sources/spotify\.rs:70(4|6): +fs::OpenOptions::new\(\)\.write\(true\)\.create_new\(true\)\.mode\(0o600\)\.open\(&(input|output)\)\.ok\(\)\?;$' 2
pin pinfail 'spotify.rs fifo/input guard cleanup' '/src/sources/spotify\.rs:7(19|20): +let _ = fs::remove_file\(&(input|output)\);$' 2
pin pinfail 'ui.rs debug log' '/src/ui\.rs:375: +if let Ok\(mut log\) = std::fs::OpenOptions::new\(\)\.create\(true\)\.append\(true\)\.open\(path\) \{$' 1
# Spawns, approved baseline: git and the panel window in sources.rs, the JXA geometry probe and mpv in
# media.rs, curl and librespot in spotify.rs. Any other spawn — a new one in sources.rs included —
# stays in the guard below.
pin pinfail 'sources.rs run() spawn' '/src/sources\.rs:20: +let mut child=Command::new\(program\)' 1
pin pinfail 'sources.rs git snapshot spawn' '/src/sources\.rs:105: +let mut child=Command::new\("git"\)' 1
pin pinfail 'sources.rs panel window spawn (text)' '/src/sources\.rs:351: +let spawned = std::process::Command::new\(bin\)\.args\(args\)\.arg\(&path\)\.spawn\(\);$' 1
pin pinfail 'sources.rs panel window spawn (markdown)' '/src/sources\.rs:366: +let spawned = std::process::Command::new\(bin\)\.args\(args\)\.arg\(&path\)\.spawn\(\);$' 1
pin pinfail 'sources.rs panel window spawn (image)' '/src/sources\.rs:376: +\.arg\("--image"\)\.arg\(&file\)\.spawn\(\);$' 1
pin pinfail 'media.rs JXA window geometry spawn' '/src/sources/media\.rs:216: +let mut child = Command::new\("osascript"\)' 1
pin pinfail 'media.rs mpv socket spawn' '/src/sources/media\.rs:468: +\.spawn\(\)\.ok\(\)\?;$' 1
pin pinfail 'spotify.rs curl spawn' '/src/sources/spotify\.rs:232: +\.spawn\(\)$' 1
pin pinfail 'spotify.rs librespot spawn' '/src/sources/spotify\.rs:770: +let mut child = Command::new\(tool\)\.args\(librespot_args' 1
# Secret guard, approved baseline (human decision L24, 2026-11-19): the Spotify bearer token travels in
# curl's argv. A token in argv is accepted as a local risk — argv is readable by the same user's other
# processes — and this decision does not move it into a config file or an environment variable. Exactly
# these two lines; any other secret-bearing name still fails.
pin secfail 'spotify.rs bearer token in curl argv' '/src/sources/spotify\.rs:3(34|51): +.*Authorization: Bearer \{token\}' 2
# Sleep guard, approved baseline: bounded waits, not polling.
pin pollfail 'sources.rs bounded child wait 20 ms' '/src/sources\.rs:112: +thread::sleep\(Duration::from_millis\(20\)\);$' 1
pin pollfail 'media.rs socket connect retry 100 ms' '/src/sources/media\.rs:472: +thread::sleep\(Duration::from_millis\(100\)\);$' 1
pin pollfail 'spotify.rs would-block retry 100 ms' '/src/sources/spotify\.rs:280: +Err\(e\) if e\.kind\(\) == std::io::ErrorKind::WouldBlock.*thread::sleep\(Duration::from_millis\(100\)\),$' 1
pin pollfail 'spotify.rs device discovery bounded poll' '/src/sources/spotify\.rs:811: +match discover_with\(.*thread::sleep\(POLL\)\) \{$' 1
# Single exception: config.rs save() writes the HUD's own --config file (temp + rename, cleanup on failure).
bad="$(grep -E 'fs::write|File::create|OpenOptions|create_dir|remove_file|remove_dir|fs::rename|SQLITE_OPEN_READ_WRITE|Connection::open\(|"send-text"|"send-keys"|"pane\.(send[a-z_]*|focus|close|run|split)"|"workspace\.(close|create)"' <<<"$prod" \
  | grep -vE '^[^:]*/src/config\.rs:[0-9]+: +(fs::write\(&tmp, body\)\.and_then\(\|_\| fs::rename\(&tmp, path\)\)|.*let _ = fs::remove_file\(&tmp\))' \
  | grep -vE '^[^:]*/src/sources\.rs:[0-9]+: +\("pane\.(focus",json!\(\{"pane_id":id\}\)\)|send_keys",json!\(\{"pane_id":id,"keys":\["f9"\]\}\)\)),?$' \
  | grep -vE '^[^:]*/src/sources\.rs:[0-9]+: +\("pane\.send_text",json!\(\{"pane_id":id,"text":"/gentle:profiles"\}\)\),?$' \
  | grep -vE '^[^:]*/src/sources\.rs:[0-9]+: +\("pane\.send_keys",json!\(\{"pane_id":id,"keys":\["Enter"\]\}\)\),?$' \
  | grep -vE '^[^:]*/src/sources/voice\.rs:[0-9]+: .*// voice-token-(save|rename)$' \
  | filter_pins)"
[ -z "$pinfail" ] || bad+=$'\n'"$pinfail"
# Voice exception (approved): voice.rs save_token() writes only the private 0600 Discord token (one create_new + one rename).
for tag in voice-token-save voice-token-rename voice-gear-spawn; do
  count="$(grep -E "/src/sources/voice\.rs:[0-9]+: .*// $tag\$" <<<"$prod" | wc -l)"
  [ "$count" -eq 1 ] || bad+=$'\n'"voice.rs: expected exactly one $tag line, found $count"
done
# Process launches: only the pinned baseline spawns, the gear launcher in voice.rs and Flameshot in screenshot.rs.
spawns="$(grep -E '\.spawn\(\)' <<<"$prod" | filter_pins | grep -vE '/src/sources/voice\.rs:[0-9]+: .*// voice-gear-spawn$' | grep -vE '/src/sources/screenshot\.rs:[0-9]+: .*// screenshot-spawn$')"
# Screenshot exception (user-approved): exactly one Flameshot launcher in screenshot.rs.
count="$(grep -E '/src/sources/screenshot\.rs:[0-9]+: .*// screenshot-spawn$' <<<"$prod" | wc -l)"
[ "$count" -eq 1 ] || bad+=$'\n'"screenshot.rs: expected exactly one screenshot-spawn line, found $count"
[ -z "$spawns" ] || bad+=$'\n'"unexpected process spawn: $spawns"
# The exception is exactly two fixed requests of each kind, only in sources.rs: the model picker's
# focus + F9 and the fixed `/gentle:profiles` command of L24. A third one still fails.
want=2
for method in focus send_keys; do
  count="$(grep -oF "\"pane.$method\"" <<<"$prod" | wc -l | tr -d ' ')"
  [ "$count" -eq "$want" ] || bad+=$'\n'"pane.$method: expected exactly $want fixed request, found $count"
done
writers="$(grep -cE 'fs::write|fs::rename' <<<"$(grep '/src/config.rs:' <<<"$prod")")"
[ "$writers" = 1 ] || { bad+=$'\n'"config.rs: expected exactly one write+rename line, found $writers"; }
[ -z "$bad" ] && pass "read-only guard" || { fail "read-only guard: write/control API in production code"; printf '%s\n' "$bad"; }
sec="$(grep -E 'auth\.json|mcp-auth|apiKey|Authorization|mis-apis' <<<"$prod" | filter_pins)"
[ -z "$sec" ] && pass "secret guard" || { fail "secret guard: secret-bearing names in production code"; printf '%s\n' "$sec"; }
[ -z "$secfail" ] || { fail "secret guard exception drifted"; printf '%s\n' "$secfail"; }
# Allowed: herdr reconnect backoff, run()'s wait while a subprocess is alive (try_wait + deadline) and
# the four pinned bounded waits.
poll="$(grep -E 'thread::sleep' <<<"$prod" | filter_pins | grep -vE 'backoff|try_wait')"
[ -z "$poll" ] && pass "no polling sleeps" || { fail "sleep outside reconnect backoff (polling?)"; echo "$poll"; }
[ -z "$pollfail" ] || { fail "sleep guard exception drifted"; printf '%s\n' "$pollfail"; }
# --pins: stop after the guards. This is the mode the portability suite runs against the REAL
# sources, so the approved pins are proven against the actual tree and any drift fails loudly
# there, not only inside the fabricated fixture.
if [ "${1:-}" = --pins ]; then
  [ $fails = 0 ] && { echo "doctor: OK (pins only)"; exit 0; } || { echo "doctor: $fails failing check(s)"; exit 1; }
fi

# Catalog: card titles (first `seg("…")`, `mark("Name")` or `mark(if … { "Name" }`) = "⌁ Name", of
# Card::new / `let mut title`) in ui.rs == '## ' headings in cards.md, same order. The optional space
# after the id and the `mark(if …)` form are what make `Card::new("changes",mark(…` and the
# state-dependent videos title visible.
code_titles="$(awk '/#\[cfg\(test\)\]/{exit}{print}' "$UI" | perl -ne 'while (/(?:Card::new\("[^"]+", ?\[?|let mut title = )(?:vec!\[seg\("([^"]+)"|mark\("([^"]+)"|mark\(if [^{}]*\{\s*"([^"]+)")/g) { print defined $1 ? "$1\n" : defined $2 ? "⌁ $2\n" : "⌁ $3\n" }' | uniq)"
doc_titles="$(awk '/^## / {sub(/^## /, ""); print}' "$CARDS")"
if [ "$code_titles" = "$doc_titles" ]; then pass "card catalog in sync ($(wc -l <<<"$code_titles") cards)"; else
  fail "card catalog out of sync: update references/cards.md"; diff <(echo "$doc_titles") <(echo "$code_titles") | sed 's/^/      /'; fi
# Render classification: the return type decides whether a card may be absent. `-> Card` always
# renders, so a missing one is a defect; `-> Option<Card>` is state-dependent and the empty-state
# snapshot may legitimately leave it out. Titles use the catalog rule above, one per fn.
card_kinds="$(awk '/#\[cfg\(test\)\]/{exit}{print}' "$UI" | perl -0777 -ne 'for my $c (split /(?=^fn )/m) { next unless $c =~ /^fn\s+\w+/; my $k = $c =~ /->\s*Option<Card>/ ? "optional" : $c =~ /->\s*Card\b/ ? "always" : next; next unless $c =~ /(?:Card::new\("[^"]+", ?\[?|let mut title = )(?:vec!\[seg\("([^"]+)"|mark\("([^"]+)"|mark\(if [^{}]*\{\s*"([^"]+)")/; print "$k\t", (defined $1 ? $1 : defined $2 ? "⌁ $2" : "⌁ $3"), "\n"; }')"
always_titles="$(awk -F'\t' '$1=="always"{print $2}' <<<"$card_kinds" | uniq)"
optional_titles="$(awk -F'\t' '$1=="optional"{print $2}' <<<"$card_kinds" | uniq)"

# Render: plain snapshot of every tab without herdr; every framed line is 1 pad + 40-column card.
if [ -x "$BIN" ]; then
  snap="$("$BIN" --pane doctor --socket /nonexistent/gs3-doctor.sock --cwd "$REPO" --once 2>/dev/null)"; rc=$?
  if [ $rc = 0 ] && [ -n "$snap" ]; then
    bad_w="$(python3 - "$snap" <<'EOF'
import sys,unicodedata
w=lambda s:sum(2 if unicodedata.east_asian_width(c) in "WF" else 0 if unicodedata.combining(c) else 1 for c in s)
for i,l in enumerate(sys.argv[1].splitlines()):
    if len(l)>1 and l[1] in "╔║╠╚" and (w(l)!=41 or l[-1] not in "╗║╣╝"): print(i+1,w(l),l)
    elif l.strip() and w(l)>42: print(i+1,w(l),l)
EOF
)"
    [ -z "$bad_w" ] && pass "--once render: every tab fits 42 columns, cards double-framed" || { fail "--once render width/frame"; echo "$bad_w" | head; }
    missing="$(while IFS= read -r t; do [ -n "$t" ] || continue; grep -qF "$t" <<<"$snap" || printf '%s\n' "$t"; done <<<"$always_titles")"
    [ -z "$missing" ] && pass "--once shows every unconditional card ($(grep -c . <<<"$always_titles"))" || fail "--once missing cards: $(tr '\n' ' ' <<<"$missing")"
    absent="$(while IFS= read -r t; do [ -n "$t" ] || continue; grep -qF "$t" <<<"$snap" || printf '%s\n' "$t"; done <<<"$optional_titles")"
    [ -z "$absent" ] || warn "conditional cards not in the empty-state render: $(tr '\n' ' ' <<<"$absent")"
  else fail "--once exited $rc"; fi
else warn "binary not built: $BIN"; fi

# Learning reminder: source changed but no skill knowledge changed.
st="$(git -C "$REPO" status --porcelain -- gs3 skills/gs3-sidebar)"
if grep -q 'gs3/' <<<"$st" && ! grep -q 'skills/gs3-sidebar/' <<<"$st"; then
  warn "gs3 changed but the skill did not: record the learning (references/lessons.md, cards.md, architecture.md, recipes.md) + mem_save"; fi

[ $fails = 0 ] && { echo "doctor: OK"; exit 0; } || { echo "doctor: $fails failing check(s)"; exit 1; }
