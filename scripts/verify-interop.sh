#!/usr/bin/env bash
# Interop verification: crocmobile (via croctest) <-> croc CLI v11.
# Covers: file/folder/text both directions, decline, cancel both directions,
# forced relay (LAN disabled), LAN-only, a croc v10 peer both directions, a
# receive onto existing files with Keep Both and Replace, a 130 MiB transfer
# in each direction that must not use Tailcat, stored transfers against a
# local store server, the Advanced options that change the wire (sender IP,
# proxies), a small-file bundle in each direction, verification words (croc
# --confirm) matched and refused from each side, a letter code, and, with PUBLIC_POOL=1,
# every public pool relay (custom, wrapper-generated and CLI-generated codes).
# Exits non-zero on first failure.
#
# Every transfer goes through a `croc relay` this script starts on free
# loopback ports (scripts/lib.sh, "The relay a harness sends through"), so a run
# needs no internet. PUBLIC_POOL=1 uses the public relay pool instead and adds
# the pool scenario (11). RELAY=host:port uses a relay that is already running
# and skips the proxy and pool scenarios.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/lib.sh
help_flag "$@"

CROC="${CROC:-${HOMEBREW_PREFIX:-/opt/homebrew}/bin/croc}"
require_croc
command -v go > /dev/null || fail "go not installed (brew install go)"
CROC_V10="${CROC_V10:-$(go env GOPATH)/bin/croc}"
V10_VERSION=$(cat scripts/croc-v10.version)
"$CROC_V10" --version 2> /dev/null | grep -wF "${V10_VERSION#v}" > /dev/null \
  || fail "croc $V10_VERSION not found at '$CROC_V10' (go install github.com/schollz/croc/v10@$V10_VERSION, or set CROC_V10)"

take_harness_lock
TMP=$(mktemp -d)
CT="$TMP/croctest"
# TMP is deleted on exit and holds the only copy of the logs, so a failed run
# prints the logs of the scenario it stopped in. Scenario N logs to $TMP/N.*,
# $TMP/Ns.* and the like.
SCENARIO=0
cleanup() {
  local rc=$? f
  kill_jobs
  if [ "$rc" -ne 0 ]; then
    for f in "$TMP/$SCENARIO"[!0-9]*; do
      [ -f "$f" ] || continue
      echo "--- $f" >&2
      tail -n 30 "$f" >&2
    done
    if [ -n "$RELAY_LOG" ]; then
      echo "--- relay log" >&2
      tail -n 30 "$RELAY_LOG" >&2
    fi
  fi
  rm -rf "$TMP"
  release_harness_lock
}
trap cleanup EXIT

use_relay "$TMP/relay.log"
# One word each, empty on the public pool: croctest takes -relay after its mode,
# the CLI takes --relay before its command.
CT_R=${RELAY:+-relay=$RELAY}
CLI_R=${RELAY:+--relay=$RELAY}

(cd crocmobile && go build -tags croc_no_tailcat -o "$CT" ./cmd/croctest)

mkdir -p "$TMP/src/sub" "$TMP/dst"
echo "small file" > "$TMP/src/a.txt"
head -c 5242880 /dev/urandom > "$TMP/src/big.bin"
echo nested > "$TMP/src/sub/b.txt"

CODE_SUFFIX=interop

await_code() { # await_code LOG: prints the code croctest announced
  local i c
  for ((i = 0; i < 100; i++)); do
    c=$(sed -n 's/^EVENT code //p' "$1")
    [ -n "$c" ] && {
      echo "$c"
      return 0
    }
    sleep 0.2
  done
  return 1
}

# A receiver that joins the relay room more than 5 s before the sender fails
# with "local discovery failed: ... i/o timeout", so a croctest sender is waited
# on, not timed.
# EVENT code fires before croc dials the relay: the relay's own log says when
# the sender is in its room (mark_relay before the sender starts, await_sender
# after; both in lib.sh). On the public pool nothing says, so await_sender
# sleeps FALLBACK_SECONDS.
sender_ready() { # sender_ready LOG [FALLBACK_SECONDS]
  await_code "$1" > /dev/null || fail "sender printed no EVENT code ($1)"
  await_sender "${2:-3}"
}

# A -only-local sender never touches a relay: the room it opens lives in its own
# process, where nothing outside can see it. The sleep is the only signal left.
local_sender_ready() { # local_sender_ready LOG
  await_code "$1" > /dev/null || fail "sender printed no EVENT code ($1)"
  sleep 3
}

# Every command logs to $TMP and ends `|| true`: under `set -e` a failing croc
# would otherwise exit before the assertion after it could name the scenario.

# 1. wrapper sends file -> CLI receives
SCENARIO=1
C=$(code f1)
mark_relay
timeout 90 "$CT" send ${CT_R:+"$CT_R"} -code "$C" "$TMP/src/a.txt" > "$TMP/1.log" 2>&1 &
sender_ready "$TMP/1.log"
(cd "$TMP/dst" && CROC_SECRET="$C" timeout 60 "$CROC" ${CLI_R:+"$CLI_R"} --yes --overwrite) > "$TMP/1.cli" 2>&1 || true
diff "$TMP/src/a.txt" "$TMP/dst/a.txt" > /dev/null || fail "send file"
wait
pass "send file"

# 2. CLI sends file -> wrapper receives (accept)
# --ignore-stdin: the CLI probes stdin for piped content and a non-tty send can
# misbehave without it. CROC_SECRET (not --code): the CLI's non-classic send
# mode refuses a custom codephrase passed via --code.
SCENARIO=2
C=$(code f2)
mark_relay
(cd "$TMP/src" && CROC_SECRET="$C" timeout 60 "$CROC" ${CLI_R:+"$CLI_R"} --disable-clipboard --ignore-stdin send a.txt) > "$TMP/2.cli" 2>&1 &
await_sender
timeout 60 "$CT" receive ${CT_R:+"$CT_R"} -out "$TMP/dst2" -answer y "$C" > "$TMP/2.log" 2>&1 || true
diff "$TMP/src/a.txt" "$TMP/dst2/a.txt" > /dev/null || fail "receive file"
grep -q "EVENT filelist" "$TMP/2.log" || fail "filelist event"
wait
pass "receive file + filelist event"

# 3. folder both directions
SCENARIO=3
C=$(code d1)
mark_relay
timeout 150 "$CT" send ${CT_R:+"$CT_R"} -code "$C" "$TMP/src" > "$TMP/3s.log" 2>&1 &
sender_ready "$TMP/3s.log"
mkdir -p "$TMP/dstdir"
(cd "$TMP/dstdir" && CROC_SECRET="$C" timeout 120 "$CROC" ${CLI_R:+"$CLI_R"} --yes --overwrite) > "$TMP/3s.cli" 2>&1 || true
diff -r "$TMP/src" "$TMP/dstdir/src" > /dev/null || fail "send folder"
wait
pass "send folder"

C=$(code d2)
mark_relay
(cd "$TMP" && CROC_SECRET="$C" timeout 120 "$CROC" ${CLI_R:+"$CLI_R"} --disable-clipboard --ignore-stdin send src) > "$TMP/3r.cli" 2>&1 &
await_sender
timeout 120 "$CT" receive ${CT_R:+"$CT_R"} -out "$TMP/dstdir2" -answer y "$C" > "$TMP/3r.log" 2>&1 || true
diff -r "$TMP/src" "$TMP/dstdir2/src" > /dev/null || fail "receive folder"
wait
pass "receive folder"

# 4. text both directions
SCENARIO=4
C=$(code t1)
mark_relay
timeout 90 "$CT" send ${CT_R:+"$CT_R"} -code "$C" -text "wrapper text" > "$TMP/4s.log" 2>&1 &
sender_ready "$TMP/4s.log"
OUT=$(cd "$TMP" && CROC_SECRET="$C" timeout 60 "$CROC" ${CLI_R:+"$CLI_R"} --yes --overwrite --stdout 2> "$TMP/4s.cli") || true
[ "$OUT" = "wrapper text" ] || fail "send text (got: $OUT)"
wait
pass "send text"

C=$(code t2)
mark_relay
CROC_SECRET="$C" timeout 60 "$CROC" ${CLI_R:+"$CLI_R"} --disable-clipboard --ignore-stdin send --text "cli text" > "$TMP/4r.cli" 2>&1 &
await_sender
timeout 60 "$CT" receive ${CT_R:+"$CT_R"} -out "$TMP/dst" -answer y "$C" > "$TMP/4.log" 2>&1 || true
grep -q "EVENT text cli text" "$TMP/4.log" || fail "receive text"
grep -q 'EVENT filelist .*"text":true' "$TMP/4.log" || fail "receive text: file list not marked text"
wait
pass "receive text"

# 5. decline notifies sender
# The croc v11 CLI sender exits 0 on a peer decline and reports it only in its
# debug log: "read error message" when it decodes the peer's error frame, then
# "peer error: refusing files". The CLI can exit before writing the second line,
# so either one counts.
PEER_ERROR='peer error: refusing files|read error message'

SCENARIO=5
C=$(code n1)
mark_relay
(
  cd "$TMP/src" && CROC_SECRET="$C" timeout 30 "$CROC" ${CLI_R:+"$CLI_R"} --debug --disable-clipboard --ignore-stdin send a.txt > "$TMP/5s.log" 2>&1
  echo "rc=$?" >> "$TMP/5s.log"
) &
await_sender
timeout 30 "$CT" receive ${CT_R:+"$CT_R"} -out "$TMP/dst" -answer n "$C" > "$TMP/5r.log" 2>&1 || true
wait
grep -q "refused files" "$TMP/5r.log" || fail "decline receiver side"
grep -Eq "$PEER_ERROR" "$TMP/5s.log" || fail "decline sender not notified"
pass "decline notifies sender"

# 6. receiver cancels mid-transfer -> sender errors out
# Throttle to 200 KB/s so the cancel lands at ~20% sent. Unthrottled loopback
# (~250 MB/s) finishes the 5 MB file before any cancel fires, reducing this to a
# test of the receiver's post-transfer hash step. Dedicated dst dir: scenario 7
# reuses big.bin and must not see this scenario's partial copy. As in scenario
# 5, the v11 CLI sender exits 0 and logs the peer's cancel only with --debug.
SCENARIO=6
C=$(code c1)
mkdir -p "$TMP/dst6"
mark_relay
(
  cd "$TMP/src" && CROC_SECRET="$C" timeout 30 "$CROC" ${CLI_R:+"$CLI_R"} --debug --disable-clipboard --ignore-stdin --throttleUpload 200k send big.bin > "$TMP/6s.log" 2>&1
  echo "rc=$?" >> "$TMP/6s.log"
) &
await_sender
timeout 30 "$CT" receive ${CT_R:+"$CT_R"} -out "$TMP/dst6" -answer y -cancel-after 6000 "$C" > "$TMP/6r.log" 2>&1 || true
wait
! diff -q "$TMP/src/big.bin" "$TMP/dst6/big.bin" > /dev/null 2>&1 || fail "receiver cancel: transfer completed anyway"
grep -q "cancelled\|error" "$TMP/6r.log" || fail "receiver cancel: receiver side"
grep -Eq "$PEER_ERROR" "$TMP/6s.log" || fail "receiver cancel: sender not notified"
pass "receiver cancel"

# 7. sender cancels mid-transfer -> receiver errors out
# Same throttle reasoning as scenario 6, mirrored. Assert the destination file
# does NOT byte-match the source: a benign reconnect warning ("error setting
# read deadline") can satisfy a bare err/refus grep even on a full transfer,
# but the content check cannot be fooled that way.
SCENARIO=7
C=$(code c2)
mkdir -p "$TMP/dst7"
mark_relay
timeout 60 "$CT" send ${CT_R:+"$CT_R"} -code "$C" -throttle 200k -cancel-after 6000 "$TMP/src/big.bin" > "$TMP/7s.log" 2>&1 &
sender_ready "$TMP/7s.log"
rc=0
(cd "$TMP/dst7" && CROC_SECRET="$C" timeout 30 "$CROC" ${CLI_R:+"$CLI_R"} --yes --overwrite) > "$TMP/7r.log" 2>&1 || rc=$?
wait
! diff -q "$TMP/src/big.bin" "$TMP/dst7/big.bin" > /dev/null 2>&1 || fail "sender cancel: transfer completed anyway"
[ "$rc" -ne 0 ] || grep -Eqi "interruption|context canceled|refus" "$TMP/7r.log" || fail "sender cancel: receiver did not error"
pass "sender cancel"

# 8. forced relay (LAN disabled both sides)
SCENARIO=8
C=$(code r1)
mark_relay
timeout 120 "$CT" send ${CT_R:+"$CT_R"} -code "$C" -no-local "$TMP/src/a.txt" > "$TMP/8.log" 2>&1 &
sender_ready "$TMP/8.log"
mkdir -p "$TMP/dst8"
(cd "$TMP/dst8" && CROC_SECRET="$C" timeout 90 "$CROC" ${CLI_R:+"$CLI_R"} --yes --overwrite) > "$TMP/8.cli" 2>&1 || true
diff "$TMP/src/a.txt" "$TMP/dst8/a.txt" > /dev/null || fail "forced relay"
wait
pass "forced relay"

# 9. LAN only (no internet relay)
# croc's sender-side local relay control port is the first configured relay port
# (9009 by default). --ip routes the receiver straight there, bypassing
# multicast discovery, while still never touching the public relay. Failing hard
# on a missing IP beats discovery-only, which finds zero peers on this class of
# network and hangs until timeout.
SCENARIO=9
C=$(code l1)
LOCAL_IP=$(local_ip)
[ -n "$LOCAL_IP" ] || fail "LAN only: no local IP, cannot bypass multicast discovery"
timeout 90 "$CT" send -code "$C" -only-local "$TMP/src/a.txt" > "$TMP/9.log" 2>&1 &
local_sender_ready "$TMP/9.log"
mkdir -p "$TMP/dst9"
(cd "$TMP/dst9" && CROC_SECRET="$C" timeout 60 "$CROC" --yes --overwrite --ip "$LOCAL_IP:9009") > "$TMP/9.cli" 2>&1 || true
diff "$TMP/src/a.txt" "$TMP/dst9/a.txt" > /dev/null || fail "LAN only"
wait
pass "LAN only"

# 10. croc v10 peer, both directions: crocmobile reports peerVersion.
# Both sides must reach the same relay room. A v10 CLI defaults to
# croc.schollz.com, which is only one of the pool relays, so outside RELAY mode
# it is pointed at the pool relay the code maps to. LAN is off on both sides:
# the v10 sender's own local relay would answer with the old relay protocol.
# The wrapper receiver is given that relay as a custom one: on the public pool
# it would ask each candidate relay for a sender with croc's local probe, which
# a v10 sender answers by hanging up, the same EOF as a sender with another
# code, so the pool path reports wrongCode for a v10 sender (crocmobile-bridge.md).
v10_relay() { if [ -n "${RELAY:-}" ]; then echo "$RELAY"; else "$CT" relay "$1"; fi; }

SCENARIO=10
C=$(code v1)
mark_relay
(cd "$TMP/src" && CROC_SECRET="$C" timeout 30 "$CROC_V10" --debug --disable-clipboard --ignore-stdin --relay "$(v10_relay "$C")" send --no-local a.txt) > "$TMP/10s.cli" 2>&1 &
await_sender
mkdir -p "$TMP/dst10"
timeout 30 "$CT" receive -relay="$(v10_relay "$C")" -no-local -out "$TMP/dst10" -answer y "$C" > "$TMP/10s.log" 2>&1 || true
wait
grep -q 'EVENT error {"code":"peerVersion"' "$TMP/10s.log" || fail "v10 sender: no peerVersion"
[ ! -e "$TMP/dst10/a.txt" ] || fail "v10 sender: file arrived"
pass "v10 sender: peerVersion"

C=$(code v2)
mark_relay
timeout 30 "$CT" send ${CT_R:+"$CT_R"} -no-local -code "$C" "$TMP/src/a.txt" > "$TMP/10r.log" 2>&1 &
sender_ready "$TMP/10r.log"
(cd "$TMP/dst10" && CROC_SECRET="$C" timeout 30 "$CROC_V10" --debug --yes --overwrite --relay "$(v10_relay "$C")") > "$TMP/10r.cli" 2>&1 || true
wait
grep -q 'EVENT error {"code":"peerVersion"' "$TMP/10r.log" || fail "v10 receiver: no peerVersion"
[ ! -e "$TMP/dst10/a.txt" ] || fail "v10 receiver: file arrived"
pass "v10 receiver: peerVersion"

# 12. receive onto existing files: Keep Both and Replace, answered at the
# prompt and preset with -yes. Keep Both leaves the old file and adds
# "a (1).txt"; Replace leaves one file with the new content. A zipped folder
# received twice into one folder hits croc's per-member overwrite question,
# which crocmobile answers from the policy: Keep Both keeps the existing
# member, Replace replaces it. The last case checks that the accept question
# croc forces under -yes when the sender ran --ask is refused with Replace.
SCENARIO=12
collide() { # collide NAME POLICY ACCEPT...
  local name=$1 policy=$2 dir="$TMP/dst12-$1" C
  shift 2
  C=$(code "c$name")
  mkdir -p "$dir"
  echo "existing file" > "$dir/a.txt"
  mark_relay
  (cd "$TMP/src" && CROC_SECRET="$C" timeout 60 "$CROC" ${CLI_R:+"$CLI_R"} --disable-clipboard --ignore-stdin send a.txt) > "$TMP/12$name.cli" 2>&1 &
  await_sender
  timeout 60 "$CT" receive ${CT_R:+"$CT_R"} -out "$dir" -policy "$policy" "$@" "$C" > "$TMP/12$name.log" 2>&1 || true
  wait
  grep -q 'EVENT done {"files":1,"success":true' "$TMP/12$name.log" || fail "$policy ($*): receive did not succeed"
  if [ "$policy" = keepBoth ]; then
    [ "$(cat "$dir/a.txt")" = "existing file" ] || fail "keepBoth ($*): existing file changed"
    diff "$TMP/src/a.txt" "$dir/a (1).txt" > /dev/null || fail "keepBoth ($*): no a (1).txt with the new content"
  else
    diff "$TMP/src/a.txt" "$dir/a.txt" > /dev/null || fail "replace ($*): file not replaced"
    [ ! -e "$dir/a (1).txt" ] || fail "replace ($*): renamed copy written"
  fi
  pass "existing file, $policy ($*)"
}
collide kp keepBoth -answer y
collide rp replace -answer y
collide ky keepBoth -yes
collide ry replace -yes

zip_twice() { # zip_twice NAME POLICY ACCEPT...
  local name=$1 policy=$2 dir="$TMP/dst12z-$1" C round
  shift 2
  for round in 1 2; do
    C=$(code "z$name$round")
    mark_relay
    (cd "$TMP/src" && CROC_SECRET="$C" timeout 60 "$CROC" ${CLI_R:+"$CLI_R"} --disable-clipboard --ignore-stdin send --zip sub) > "$TMP/12z$name$round.cli" 2>&1 &
    await_sender
    timeout 60 "$CT" receive ${CT_R:+"$CT_R"} -out "$dir" -policy "$policy" "$@" "$C" > "$TMP/12z$name$round.log" 2>&1 || true
    wait
    grep -q '"success":true' "$TMP/12z$name$round.log" || fail "zipped folder $policy ($*), round $round: receive did not succeed"
    [ ! -e "$dir/sub.zip" ] || fail "zipped folder $policy ($*), round $round: archive left behind"
    [ "$round" = 2 ] || echo "local edit" > "$dir/sub/b.txt"
  done
  if [ "$policy" = keepBoth ]; then
    [ "$(cat "$dir/sub/b.txt")" = "local edit" ] || fail "zipped folder keepBoth ($*): existing member changed"
  else
    diff "$TMP/src/sub/b.txt" "$dir/sub/b.txt" > /dev/null || fail "zipped folder replace ($*): existing member not replaced"
  fi
  pass "zipped folder received twice, $policy ($*)"
}
zip_twice kp keepBoth -answer y
zip_twice rp replace -answer y
zip_twice ky keepBoth -yes
zip_twice ry replace -yes

C=$(code ask12)
mkdir -p "$TMP/dst12-ask"
mark_relay
(cd "$TMP/src" && CROC_SECRET="$C" timeout 60 "$CROC" ${CLI_R:+"$CLI_R"} --disable-clipboard --ignore-stdin --ask send a.txt) > "$TMP/12ask.cli" 2>&1 &
await_sender
timeout 60 "$CT" receive ${CT_R:+"$CT_R"} -out "$TMP/dst12-ask" -policy replace -yes "$C" > "$TMP/12ask.log" 2>&1 || true
wait
grep -q 'EVENT error {"code":"refused"' "$TMP/12ask.log" || fail "sender --ask under -yes with replace: not refused"
[ ! -e "$TMP/dst12-ask/a.txt" ] || fail "sender --ask under -yes with replace: file arrived"
pass "sender --ask under -yes with replace: refused"

# 14. stored transfers against a local croc store server, no relay and
# no internet: crocmobile uploads and the CLI downloads, the CLI uploads and
# crocmobile downloads, and a revoked transfer no longer downloads. Every upload
# lasts an hour, allows the downloads the case needs, and is revoked at the end.
# The CLI's revoke receipts go to a throwaway config dir.
SCENARIO=14
mkdir -p "$TMP/store14" "$TMP/croc-config14"
"$CT" store-server "$TMP/store14" > "$TMP/14srv.log" 2>&1 &
STORE_PID=$!
STORE=""
for _ in $(seq 1 50); do
  STORE=$(sed -n 's/^STORE-URL //p' "$TMP/14srv.log")
  [ -n "$STORE" ] && break
  sleep 0.2
done
[ -n "$STORE" ] || fail "store server did not start"
field() { # field LOGFILE KEY: a string value from the EVENT stored receipt
  sed -n "s/.*\"$2\":\"\\([^\"]*\\)\".*/\\1/p" "$1" | head -1
}
cli_store() { CROC_CONFIG_DIR="$TMP/croc-config14" "$CROC" --disable-clipboard "$@"; }

# 14a. wrapper uploads two files (the 5 MiB one spans two chunks), CLI downloads.
# Two downloads allowed so one is left at revoke time: the last download makes
# the server answer revoke with 410, which counts as revoked, so a broken revoke
# would still pass 14b and 14c.
"$CT" store-send -server "$STORE" -downloads 2 -lifetime 3600 "$TMP/src/a.txt" "$TMP/src/big.bin" > "$TMP/14a.log" 2>&1 || fail "store send (wrapper)"
LINK=$(field "$TMP/14a.log" link)
ID=$(field "$TMP/14a.log" id)
TOKEN=$(field "$TMP/14a.log" uploadToken)
[ -n "$LINK" ] && [ -n "$ID" ] && [ -n "$TOKEN" ] || fail "store send (wrapper): no receipt"
grep -q 'EVENT done {"files":2,"success":true' "$TMP/14a.log" || fail "store send (wrapper): no success summary"
mkdir -p "$TMP/dst14a"
CROC_STORE_TOKEN="$LINK" timeout 60 "$CROC" --yes --out "$TMP/dst14a" > "$TMP/14a.cli" 2>&1 || true
diff "$TMP/src/a.txt" "$TMP/dst14a/a.txt" > /dev/null || fail "store send (wrapper) -> CLI receive: a.txt"
diff "$TMP/src/big.bin" "$TMP/dst14a/big.bin" > /dev/null || fail "store send (wrapper) -> CLI receive: big.bin"
pass "store: wrapper upload, CLI download"

# 14b. revoke from the wrapper, then the transfer is gone for the CLI
"$CT" store-revoke "$STORE" "$ID" "$TOKEN" > "$TMP/14b.log" 2>&1 || fail "store revoke (wrapper)"
grep -q 'EVENT revoked' "$TMP/14b.log" || fail "store revoke (wrapper): no revoked event"
"$CT" store-revoke "$STORE" "$ID" "$TOKEN" > "$TMP/14b2.log" 2>&1 || fail "store revoke twice: a missing transfer must count as revoked"
mkdir -p "$TMP/dst14b"
CROC_STORE_TOKEN="$LINK" timeout 60 "$CROC" --yes --out "$TMP/dst14b" > "$TMP/14b.cli" 2>&1 && fail "revoked transfer still downloads (CLI)"
[ -z "$(ls -A "$TMP/dst14b")" ] || fail "revoked transfer wrote files (CLI)"
pass "store: revoke, then CLI download fails"

# 14c. CLI uploads, wrapper downloads, then the CLI revokes and the wrapper's
# download fails with storeExpired
cli_store --ignore-stdin store --url "$STORE" --downloads 2 --expiration 1h "$TMP/src/a.txt" "$TMP/src/big.bin" > "$TMP/14c.cli" 2>&1 || fail "store send (CLI)"
LINK=$(grep -o 'http://127.0.0.1:[0-9]*/s/[A-Za-z0-9_-]*#v1\.[A-Za-z0-9_-]*' "$TMP/14c.cli" | head -1)
ID=${LINK#*/s/}
ID=${ID%%#*}
[ -n "$LINK" ] && [ -n "$ID" ] || fail "store send (CLI): no link in its output"
timeout 60 "$CT" store-receive -out "$TMP/dst14c" -answer y "$LINK" > "$TMP/14c.log" 2>&1 || true
grep -q 'EVENT filelist' "$TMP/14c.log" || fail "store receive: no filelist event"
diff "$TMP/src/a.txt" "$TMP/dst14c/a.txt" > /dev/null || fail "store send (CLI) -> wrapper receive: a.txt"
diff "$TMP/src/big.bin" "$TMP/dst14c/big.bin" > /dev/null || fail "store send (CLI) -> wrapper receive: big.bin"
cli_store --revoke "$ID" > "$TMP/14c.revoke" 2>&1 || fail "store revoke (CLI)"
timeout 60 "$CT" store-receive -out "$TMP/dst14c2" -answer y "$LINK" > "$TMP/14c2.log" 2>&1 && fail "revoked transfer still downloads (wrapper)"
grep -q 'EVENT error {"code":"storeExpired"' "$TMP/14c2.log" || fail "revoked transfer: not storeExpired"
pass "store: CLI upload, wrapper download, revoke, then wrapper download fails"

# 14d. a receive onto an existing name: Keep Both adds "a (1).txt", Replace
# overwrites, and a declined preview leaves the transfer downloadable
"$CT" store-send -server "$STORE" -downloads 3 -lifetime 3600 "$TMP/src/a.txt" > "$TMP/14d.log" 2>&1 || fail "store send for collision"
LINK=$(field "$TMP/14d.log" link)
ID=$(field "$TMP/14d.log" id)
TOKEN=$(field "$TMP/14d.log" uploadToken)
mkdir -p "$TMP/dst14d"
echo "existing file" > "$TMP/dst14d/a.txt"
timeout 60 "$CT" store-receive -out "$TMP/dst14d" -answer n "$LINK" > "$TMP/14d0.log" 2>&1 && fail "declined store receive exited 0"
grep -q 'EVENT error {"code":"refused"' "$TMP/14d0.log" || fail "declined store receive: not refused"
[ "$(cat "$TMP/dst14d/a.txt")" = "existing file" ] || fail "declined store receive changed the existing file"
[ "$(find "$TMP/dst14d" -type f | wc -l | tr -d ' ')" = 1 ] || fail "declined store receive wrote files"
timeout 60 "$CT" store-receive -out "$TMP/dst14d" -answer y -policy keepBoth "$LINK" > "$TMP/14d1.log" 2>&1 || fail "store receive, keepBoth"
[ "$(cat "$TMP/dst14d/a.txt")" = "existing file" ] || fail "store keepBoth: existing file changed"
diff "$TMP/src/a.txt" "$TMP/dst14d/a (1).txt" > /dev/null || fail "store keepBoth: no a (1).txt with the new content"
timeout 60 "$CT" store-receive -out "$TMP/dst14d" -answer y -policy replace "$LINK" > "$TMP/14d2.log" 2>&1 || fail "store receive, replace"
diff "$TMP/src/a.txt" "$TMP/dst14d/a.txt" > /dev/null || fail "store replace: file not replaced"
"$CT" store-revoke "$STORE" "$ID" "$TOKEN" > "$TMP/14d3.log" 2>&1 || fail "store revoke after collision cases"
pass "store: existing file with Keep Both and Replace, decline keeps the transfer"
# Later scenarios end in a bare `wait`, which would wait on the server forever.
kill "$STORE_PID"
wait "$STORE_PID" 2> /dev/null || true

# 15. Advanced options that change the wire, against the croc v11 CLI with
# the matching flag. What each case pins down was observed with croc v11.6.8:
#  - sender IP: the sender's local relay listens on croc's default ports, 9009
#    and the four after it, so a receiver given the sender IP reaches it
#    there, and the banner it reads lists the data ports. A CLI sender on
#    another port is reached by the same setting.
#  - proxies: further down, with the public pool.
# The CLI runs with a throwaway config dir, because it remembers its flags.
SCENARIO=15
CFG15="$TMP/croc-config15"
mkdir -p "$CFG15"
# A pool relay admits 30 connections a minute from one address, and scenario 12
# spends most of that; see scenario 11.
[ -n "${RELAY:-}" ] || sleep 60

default_ports_free() { # the sender's local relay needs 9009 to 9013; wait up to 30 s for them
  local k i busy
  for ((k = 0; k < 30; k++)); do
    busy=0
    for i in 0 1 2 3 4; do
      (exec 3<> "/dev/tcp/127.0.0.1/$((9009 + i))") 2> /dev/null && busy=1
    done
    [ "$busy" = 0 ] && return 0
    sleep 1
  done
  fail "ports 9009 to 9013 are in use on this host: a wrapper sender listens on them"
}

# 15 sender IP. -only-local keeps the relay out of it: the receiver can reach
# the sender only at the address it was given, croc's default port 9009.
default_ports_free
C=$(code pt1)
mkdir -p "$TMP/dst15pt1"
timeout 90 "$CT" send -only-local -code "$C" "$TMP/src/big.bin" > "$TMP/15pt1.log" 2>&1 &
local_sender_ready "$TMP/15pt1.log"
(cd "$TMP/dst15pt1" && CROC_CONFIG_DIR="$CFG15" CROC_SECRET="$C" timeout 60 "$CROC" --debug --yes --overwrite --ip "127.0.0.1:9009") > "$TMP/15pt1.cli" 2>&1 || true
wait
cmp -s "$TMP/src/big.bin" "$TMP/dst15pt1/big.bin" || fail "sender IP: wrapper send, CLI receive --ip 127.0.0.1:9009: bytes differ"
grep -q "banner: 9010,9011,9012,9013$" "$TMP/15pt1.cli" || fail "sender IP: banner is not the four data ports after 9009"
pass "sender IP: wrapper sends on its default ports, CLI receives --ip 127.0.0.1:9009 over 9010 to 9013"

P=$(free_port) || fail "sender IP: no free port range"
C=$(code pt2)
mkdir -p "$TMP/dst15pt2"
(cd "$TMP/src" && CROC_CONFIG_DIR="$CFG15" CROC_SECRET="$C" timeout 90 "$CROC" --debug --disable-clipboard --ignore-stdin --local send --port "$P" --transfers 2 big.bin) > "$TMP/15pt2.cli" 2>&1 &
await_log "$TMP/15pt2.cli" "local connection established" 30 || fail "sender IP: the CLI sender never joined its local relay"
timeout 60 "$CT" receive -ip "127.0.0.1:$P" -out "$TMP/dst15pt2" -answer y "$C" > "$TMP/15pt2.log" 2>&1 || true
wait
cmp -s "$TMP/src/big.bin" "$TMP/dst15pt2/big.bin" || fail "sender IP: CLI send --port $P, wrapper receive -ip: bytes differ"
pass "sender IP: CLI sends --port $P, wrapper receives -ip 127.0.0.1:$P"

# A sender IP with nothing listening fails at once, instead of falling back to a relay.
P=$(free_port) || fail "sender IP: no free port range"
timeout 30 "$CT" receive -ip "127.0.0.1:$P" -out "$TMP/dst15pt3" -answer y "$(code pt3)" > "$TMP/15pt3.log" 2>&1 && fail "sender IP: receive from a dead sender IP exited 0"
grep -q 'EVENT error {"code":"relayUnreachable"' "$TMP/15pt3.log" || fail "sender IP: dead sender IP: not relayUnreachable"
pass "sender IP: a sender IP with nothing listening fails with relayUnreachable"

# 13. Large files without Tailcat. crocmobile is built with croc's
# croc_no_tailcat tag, so a transfer of 128 MiB or more, which the stock CLI
# would race over Tailcat against a Tailcat-capable peer, goes over the relay
# here. The CLI runs with its default --transport auto. Its --debug log tells
# the two cases apart (observed with croc v11.6.8):
#  - a Tailcat-capable peer: "tailcat-offer", "starting Tailcat server", and a
#    "selected staged croc relay data transport" or "... after Tailcat
#    fallback" line;
#  - this build: the plain line "selected croc relay data transport" and none
#    of those. The CLI still logs "selected=derp" for its size decision and
#    "Tailcat bootstrap region prepared": neither means Tailcat carried data.
# The CLI may try to reach tailcat.dev either way; the transfer completes
# without it, so this scenario needs no public relay.
# A CLI sender that requires Tailcat (--transport derp) cannot send to this
# build. Only a sender has --transport, so the wrapper is the receiver: it
# fails with croc's own message, promptly, and does not hang.
SCENARIO=13
head -c 136314880 /dev/urandom > "$TMP/huge.bin"
L="$TMP/13s"
C=$(code ls)
mkdir -p "$L"
mark_relay
timeout 300 "$CT" send ${CT_R:+"$CT_R"} -code "$C" "$TMP/huge.bin" > "$L.log" 2>&1 &
sender_ready "$L.log"
(cd "$L" && CROC_SECRET="$C" timeout 280 "$CROC" ${CLI_R:+"$CLI_R"} --debug --yes --overwrite) > "$L.cli" 2>&1 || true
wait
cmp -s "$TMP/huge.bin" "$L/huge.bin" || fail "large send: wrapper send of 130 MiB, CLI receive"
no_tailcat "$L.cli" "large send"
pass "large files: wrapper sends 130 MiB, CLI receives it over the relay, no Tailcat offer"

L="$TMP/13r"
C=$(code lr)
mark_relay
(cd "$TMP" && CROC_SECRET="$C" timeout 300 "$CROC" ${CLI_R:+"$CLI_R"} --debug --disable-clipboard --ignore-stdin send huge.bin) > "$L.cli" 2>&1 &
await_sender
timeout 280 "$CT" receive ${CT_R:+"$CT_R"} -out "$L" -answer y "$C" > "$L.log" 2>&1 || true
wait
cmp -s "$TMP/huge.bin" "$L/huge.bin" || fail "large receive: wrapper receive of 130 MiB from the CLI"
no_tailcat "$L.cli" "large receive"
pass "large files: wrapper receives 130 MiB from the CLI over the relay, no Tailcat offer"
rm -f "$TMP/huge.bin" "$TMP"/13[sr]/huge.bin

L="$TMP/13d"
C=$(code ld)
mkdir -p "$L"
mark_relay
(cd "$TMP/src" && CROC_SECRET="$C" timeout 60 "$CROC" ${CLI_R:+"$CLI_R"} --debug --disable-clipboard --ignore-stdin send --transport derp a.txt) > "$L.cli" 2>&1 &
await_sender
started=$SECONDS
timeout 60 "$CT" receive ${CT_R:+"$CT_R"} -out "$L" -answer y "$C" > "$L.log" 2>&1 && fail "derp sender: wrapper receive exited 0"
[ $((SECONDS - started)) -lt 30 ] || fail "derp sender: wrapper receive took $((SECONDS - started)) s to fail (a hang)"
wait
grep -q 'EVENT error {"code":"other","message":"peer requires Tailcat, but Tailcat is disabled or unavailable locally"}' "$L.log" || fail "derp sender: wrapper receive did not report croc's peer-requires-Tailcat error"
[ ! -e "$L/a.txt" ] || fail "derp sender: a file was received"
pass "derp sender: CLI --transport derp to the wrapper fails with croc's peer-requires-Tailcat error, no hang"

if [ -n "$RELAY" ] && [ -z "$RELAY_LOG" ]; then
  echo "SKIP: proxy cases (15): RELAY=$RELAY is not a relay this run started, and croc's dialer reaches a local address without the proxy"
  echo "ALL INTEROP CHECKS PASSED (relay $RELAY; proxy and public pool scenarios skipped)"
  exit 0
fi

# 15 proxies: the transfer goes through a croctest proxy that counts the
# connections it tunnels. -no-local keeps the data off the LAN. croc's dialer
# (comm.NewConnection) sends an address through the proxy unless
# utils.IsLocalIP says it is local, and that check is on the address as written:
# an IP literal like 127.0.0.1 is local, but a name is never resolved first. So
# the wrapper dials the local relay as localhost:PORT and the tunnel count
# proves the proxy carried it. The CLI side takes no proxy and keeps the IP.
# Nothing is assumed about an address from RELAY=, hence the skip above.
SCENARIO=15
PX_R=${RELAY_LOG:+-relay=localhost:${RELAY##*:}}
start_proxy() { # start_proxy KIND: sets PROXY_PID and PROXY_ADDR
  "$CT" "$1-proxy" > "$TMP/15px-$1.log" 2>&1 &
  PROXY_PID=$!
  PROXY_ADDR=""
  for _ in $(seq 1 50); do
    PROXY_ADDR=$(sed -n 's/^PROXY-ADDR //p' "$TMP/15px-$1.log")
    [ -n "$PROXY_ADDR" ] && break
    sleep 0.2
  done
  [ -n "$PROXY_ADDR" ] || fail "$1 proxy did not start"
}
tunnels() { grep -c '^PROXY-TUNNEL' "$TMP/15px-$1.log" || true; }

proxy_send() { # proxy_send KIND FLAG: wrapper sends through the proxy, CLI receives
  local kind=$1 flag=$2 L="$TMP/15px-$1-send" C job
  C=$(code "px$kind")
  mkdir -p "$L"
  start_proxy "$kind"
  mark_relay
  timeout 100 "$CT" send ${PX_R:+"$PX_R"} -no-local "$flag" "$PROXY_ADDR" -code "$C" "$TMP/src/a.txt" > "$L.log" 2>&1 &
  job=$!
  sender_ready "$L.log" 4
  (cd "$L" && CROC_CONFIG_DIR="$CFG15" CROC_SECRET="$C" timeout 80 "$CROC" ${CLI_R:+"$CLI_R"} --debug --yes --overwrite) > "$L.cli" 2>&1 || true
  wait "$job" || true
  kill "$PROXY_PID"
  wait "$PROXY_PID" 2> /dev/null || true
  cmp -s "$TMP/src/a.txt" "$L/a.txt" || fail "$kind proxy: wrapper send: bytes differ"
  [ "$(tunnels "$kind")" -ge 1 ] || fail "$kind proxy: wrapper send tunnelled no connection"
  pass "$kind proxy: wrapper $flag sends through $(tunnels "$kind") tunnelled connections"
}
proxy_receive() { # proxy_receive KIND FLAG: CLI sends, wrapper receives through the proxy
  local kind=$1 flag=$2 L="$TMP/15px-$1-recv" C job
  C=$(code "py$kind")
  mkdir -p "$L"
  start_proxy "$kind"
  mark_relay
  (cd "$TMP/src" && CROC_CONFIG_DIR="$CFG15" CROC_SECRET="$C" timeout 100 "$CROC" ${CLI_R:+"$CLI_R"} --debug --disable-clipboard --ignore-stdin send --no-local --no-multi a.txt) > "$L.cli" 2>&1 &
  job=$!
  await_sender 4
  timeout 80 "$CT" receive ${PX_R:+"$PX_R"} -no-local "$flag" "$PROXY_ADDR" -out "$L" -answer y "$C" > "$L.log" 2>&1 || true
  wait "$job" || true
  kill "$PROXY_PID"
  wait "$PROXY_PID" 2> /dev/null || true
  cmp -s "$TMP/src/a.txt" "$L/a.txt" || fail "$kind proxy: wrapper receive: bytes differ"
  [ "$(tunnels "$kind")" -ge 1 ] || fail "$kind proxy: wrapper receive tunnelled no connection"
  pass "$kind proxy: wrapper $flag receives through $(tunnels "$kind") tunnelled connections"
}
proxy_send socks5 -socks5
proxy_receive socks5 -socks5
proxy_send http -connect
proxy_receive http -connect

# 16. small-file bundle, both directions. croc 11.6 moves a run of 4 or more
# small files as one bundle, which never moves croc's current file index
# (docs/knowledge/crocmobile-bridge.md, "Small-file bundles"). 20 x 64 KiB at
# 200 KB/s makes the bundle last about 6 s, long enough for the wrapper to
# report its bytes moving instead of sitting at 0%.
SCENARIO=16
# bundle_progress LOG prints how many progress events report a new byte count
# between 0 and the total, and fails if bytesFinished + fileSent ever falls or
# passes totalSize. An event can start mid-line, after croc's own progress bar
# on the same stderr.
bundle_progress() {
  awk '/EVENT progress \{/ {
    s = $0; sub(/.*"fileSent":/, "", s)
    f = $0; sub(/.*"bytesFinished":/, "", f)
    t = $0; sub(/.*"totalSize":/, "", t)
    done = s + f; total = t + 0
    if (done < last || done > total) { bad = "bytes done " done " after " last ", total " total; exit }
    if (done > last && done < total) moved++
    last = done
  }
  END {
    if (bad != "") { print bad; exit 1 }
    print moved + 0
  }' "$1"
}
mkdir -p "$TMP/many/many"
for i in $(seq 1 20); do head -c 65536 /dev/urandom > "$TMP/many/many/f$i.bin"; done
C=$(code b1)
mark_relay
(cd "$TMP/many" && CROC_SECRET="$C" timeout 90 "$CROC" ${CLI_R:+"$CLI_R"} --disable-clipboard --ignore-stdin --throttleUpload 200k send many) > "$TMP/16r.cli" 2>&1 &
await_sender
timeout 90 "$CT" receive ${CT_R:+"$CT_R"} -out "$TMP/16r" -yes "$C" > "$TMP/16r.log" 2>&1 || true
wait
diff -r "$TMP/many/many" "$TMP/16r/many" > /dev/null || fail "bundle receive: files differ"
moved=$(bundle_progress "$TMP/16r.log") || fail "bundle receive: $moved"
[ "$moved" -ge 5 ] || fail "bundle receive: bytes moved in only $moved progress events"
pass "bundle receive: bytes moved in $moved progress events, never falling or passing the total"

C=$(code b2)
mark_relay
timeout 90 "$CT" send ${CT_R:+"$CT_R"} -code "$C" -throttle 200k "$TMP/many/many" > "$TMP/16s.log" 2>&1 &
sender_ready "$TMP/16s.log"
mkdir -p "$TMP/16s"
(cd "$TMP/16s" && CROC_SECRET="$C" timeout 90 "$CROC" ${CLI_R:+"$CLI_R"} --yes --overwrite) > "$TMP/16s.cli" 2>&1 || true
wait
diff -r "$TMP/many/many" "$TMP/16s/many" > /dev/null || fail "bundle send: files differ"
moved=$(bundle_progress "$TMP/16s.log") || fail "bundle send: $moved"
[ "$moved" -ge 5 ] || fail "bundle send: bytes moved in only $moved progress events"
pass "bundle send: bytes moved in $moved progress events, never falling or passing the total"

# 17. verification words (croc 11.6.8 --confirm). Either side's request makes
# both compare two words before any file data moves; croctest answers EVENT
# verify with -verify, the CLI reads y or n on stdin (--ignore-stdin keeps its
# piped-content probe off the answer). A refusal fails both sides: the refusing
# side with verifyRefused, the other with verifyDeclined. A CLI on that other
# side prints "peer refused SAS verification" or, over a real relay where the
# closed connection can arrive first, "EOF"; either way no file arrives.
SCENARIO=17
C=$(code v1)
mkdir -p "$TMP/17a"
mark_relay
(cd "$TMP/src" && printf 'y\n' | CROC_SECRET="$C" timeout 60 "$CROC" ${CLI_R:+"$CLI_R"} --disable-clipboard --ignore-stdin --confirm send a.txt) > "$TMP/17a.cli" 2>&1 &
await_sender
timeout 60 "$CT" receive ${CT_R:+"$CT_R"} -out "$TMP/17a" -answer y -verify match "$C" > "$TMP/17a.log" 2>&1 || true
wait
grep -q 'EVENT verify {"words":\["[a-z]*","[a-z]*"\]}' "$TMP/17a.log" || fail "CLI --confirm sender: no EVENT verify with two words"
diff "$TMP/src/a.txt" "$TMP/17a/a.txt" > /dev/null || fail "CLI --confirm sender, words match: file differs"
pass "CLI --confirm sender, words match: received"

C=$(code v2)
mkdir -p "$TMP/17b"
mark_relay
(cd "$TMP/src" && printf 'y\n' | CROC_SECRET="$C" timeout 60 "$CROC" ${CLI_R:+"$CLI_R"} --disable-clipboard --ignore-stdin send a.txt) > "$TMP/17b.cli" 2>&1 &
await_sender
timeout 60 "$CT" receive ${CT_R:+"$CT_R"} -out "$TMP/17b" -answer y -confirm -verify nomatch "$C" > "$TMP/17b.log" 2>&1 || true
wait
grep -q 'EVENT error {"code":"verifyRefused"' "$TMP/17b.log" || fail "wrapper -confirm refuses: not verifyRefused"
grep -qE 'peer refused SAS verification|EOF$' "$TMP/17b.cli" || fail "wrapper -confirm refuses: CLI did not fail"
[ ! -e "$TMP/17b/a.txt" ] || fail "wrapper -confirm refuses: file arrived"
pass "wrapper -confirm receiver says the words differ: both sides fail"

C=$(code v3)
mkdir -p "$TMP/17c"
mark_relay
timeout 60 "$CT" send ${CT_R:+"$CT_R"} -code "$C" -confirm -verify match "$TMP/src/a.txt" > "$TMP/17c.log" 2>&1 &
sender_ready "$TMP/17c.log"
(cd "$TMP/17c" && printf 'n\n' | CROC_SECRET="$C" timeout 60 "$CROC" ${CLI_R:+"$CLI_R"} --ignore-stdin --yes --overwrite) > "$TMP/17c.cli" 2>&1 || true
wait
grep -q 'EVENT error {"code":"verifyDeclined"' "$TMP/17c.log" || fail "CLI receiver refuses: wrapper sender not verifyDeclined"
[ ! -e "$TMP/17c/a.txt" ] || fail "CLI receiver refuses: file arrived"
pass "CLI receiver says the words differ: wrapper sender reports verifyDeclined"

# 18. letter code (croc 11.6.8 --letters): three groups of eight letters.
SCENARIO=18
mkdir -p "$TMP/18"
mark_relay
timeout 60 "$CT" send ${CT_R:+"$CT_R"} -letters "$TMP/src/a.txt" > "$TMP/18.log" 2>&1 &
sender_ready "$TMP/18.log"
C=$(await_code "$TMP/18.log")
[[ "$C" =~ ^[a-z]{8}-[a-z]{8}-[a-z]{8}$ ]] || fail "letter code: '$C' is not three groups of eight letters"
(cd "$TMP/18" && CROC_SECRET="$C" timeout 60 "$CROC" ${CLI_R:+"$CLI_R"} --yes --overwrite) > "$TMP/18.cli" 2>&1 || true
wait
diff "$TMP/src/a.txt" "$TMP/18/a.txt" > /dev/null || fail "letter code: CLI did not receive"
pass "letter code: CLI receives"

if [ -z "${PUBLIC_POOL:-}" ]; then # use_relay accepted only empty or 1
  echo "SKIP: public relay pool (11): set PUBLIC_POOL=1"
  echo "ALL INTEROP CHECKS PASSED (local relay $RELAY; public pool scenario skipped)"
  exit 0
fi

# 11. public relay pool: every pool relay, both directions, with custom codes
# and with wrapper-generated codes forced to each relay, plus one CLI-generated
# code. LAN is off on both sides, so a transfer completes only when both sides
# chose the same relay. The CLI's --debug log names the index it chose.
# A relay admits 30 connections a minute from one address, and a multiplexed
# transfer opens 9 per peer, so the earlier scenarios can exhaust a relay and
# make these fail with "relay admission rate limited". Hence: a wait for their
# admissions to age out, multiplexing off (2 connections per peer), and one pass
# over the pool per kind of transfer, so no relay is used twice in a row.
SCENARIO=11
pool_code() { # pool_code PREFIX RELAY
  local k c
  for ((k = 0; k < 64; k++)); do
    c=$(code "$1$k")
    [ "$("$CT" relay "$c")" = "$2" ] && {
      echo "$c"
      return 0
    }
  done
  return 1
}
pool_send_custom() { # pool_send_custom INDEX RELAY
  local L="$TMP/11-$1-cs" C
  C=$(pool_code "p$1" "$2") || fail "relay $1: no custom code maps to $2"
  mark_relay
  timeout 120 "$CT" send -no-local -code "$C" "$TMP/src/a.txt" > "$L.log" 2>&1 &
  sender_ready "$L.log"
  mkdir -p "$L"
  (cd "$L" && CROC_SECRET="$C" timeout 90 "$CROC" --debug --yes --overwrite) > "$L.cli" 2>&1 || true
  wait
  diff "$TMP/src/a.txt" "$L/a.txt" > /dev/null || fail "relay $1: wrapper custom-code send"
  grep -q "EVENT relay $2" "$L.log" || fail "relay $1: wrapper send not on $2"
  grep -q "public relay index $1 selected: $2" "$L.cli" || fail "relay $1: CLI receive not on $2"
  pass "relay $1 ($2): wrapper sends, custom code"
}
pool_receive_custom() { # pool_receive_custom INDEX RELAY
  local L="$TMP/11-$1-cr" C
  C=$(pool_code "q$1" "$2") || fail "relay $1: no custom code maps to $2"
  mark_relay
  (cd "$TMP/src" && CROC_SECRET="$C" timeout 120 "$CROC" --debug --ignore-stdin --disable-clipboard send --no-local --no-multi a.txt) > "$L.cli" 2>&1 &
  await_sender
  timeout 90 "$CT" receive -no-local -out "$L" -answer y "$C" > "$L.log" 2>&1 || true
  wait
  diff "$TMP/src/a.txt" "$L/a.txt" > /dev/null || fail "relay $1: wrapper custom-code receive"
  grep -q "EVENT relay $2" "$L.log" || fail "relay $1: wrapper receive not on $2"
  grep -q "public relay index $1 selected: $2" "$L.cli" || fail "relay $1: CLI send not on $2"
  pass "relay $1 ($2): wrapper receives, custom code"
}
pool_send_generated() { # pool_send_generated INDEX RELAY
  local L="$TMP/11-$1-gs" C
  timeout 120 "$CT" send -no-local -relay-index "$1" "$TMP/src/a.txt" > "$L.log" 2>&1 &
  C=$(await_code "$L.log") || fail "relay $1: wrapper printed no generated code"
  grep -q "EVENT relay $2" "$L.log" || fail "relay $1: generated code not on $2"
  sleep 3 # a pool relay's log is not ours to read: no signal, so a fixed wait
  mkdir -p "$L"
  (cd "$L" && CROC_SECRET="$C" timeout 90 "$CROC" --debug --yes --overwrite) > "$L.cli" 2>&1 || true
  wait
  diff "$TMP/src/a.txt" "$L/a.txt" > /dev/null || fail "relay $1: wrapper generated-code send"
  grep -q "public relay index $1 selected: $2" "$L.cli" || fail "relay $1: CLI receive not on $2"
  pass "relay $1 ($2): wrapper sends, generated code"
}
POOL=$("$CT" relays)
[ -n "$POOL" ] || fail "relay pool: empty"
sleep 60
for leg in pool_send_custom pool_receive_custom pool_send_generated; do
  i=0
  for R in $POOL; do
    "$leg" "$i" "$R"
    i=$((i + 1))
  done
done

# The CLI caches the relay its latency probe picks, so this covers one index.
L="$TMP/11-cli"
(cd "$TMP/src" && timeout 120 "$CROC" --debug --ignore-stdin --disable-clipboard send --no-local --no-multi a.txt) > "$L.cli" 2>&1 &
for ((k = 0; k < 100; k++)); do
  C=$(sed -n 's|.*getcroc.com/?code=||p' "$L.cli")
  [ -n "$C" ] && break
  sleep 0.2
done
[ -n "$C" ] || fail "CLI-generated code: CLI printed no code"
R=$(sed -n 's/.*public relay index [0-9]* selected: //p' "$L.cli")
[ -n "$R" ] || fail "CLI-generated code: CLI logged no relay"
timeout 90 "$CT" receive -no-local -out "$L" -answer y "$C" > "$L.log" 2>&1 || true
wait
diff "$TMP/src/a.txt" "$L/a.txt" > /dev/null || fail "CLI-generated code receive"
grep -q "EVENT relay $R" "$L.log" || fail "CLI-generated code: wrapper not on $R"
pass "CLI-generated code ($R)"

echo "ALL INTEROP CHECKS PASSED"
