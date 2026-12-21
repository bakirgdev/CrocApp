#!/bin/sh
# shellcheck shell=busybox
# Keeps status.crocapp.dev (a HetrixTools status page) in step, once an hour:
# counts the bytes relay.crocapp.dev sends, gives every relay in croc's public
# list an uptime monitor on the page, and rewrites the page's explanation with
# both. Runs as the `status` service in ../compose.yml, beside the relay and not
# inside it, so a failure here never stops croc.
#
# HETRIX_API_KEY comes from /etc/crocapp/status.env on the host, mounted at
# /run/crocapp. Its scope:
# v3 GET Uptime Monitors, GET Status Pages, POST and DELETE Status Page
# Monitors; v2 Add and Delete Uptime Monitor, Set Bulk Report Announcement.
#
# `status-sync.sh` loops; `status-sync.sh sync` runs one sync and exits non-zero
# on any failure (the loop runs it as its own process so `set -e` holds there).
set -eu -o pipefail # a failed API read must stop the sync, not look like no monitors

page=6bf5487bca74733e070efe33c1795e1d # status.crocapp.dev
self=relay.crocapp.dev                # has its own IPv4 and IPv6 monitors
owned='croc public relay pool'        # in the category of every monitor this script owns
samples=/data/relayed                 # one "epoch bytes" line per sync, 30 days
api3=https://api.hetrixtools.com/v3

# Counts the bytes the relay sends from its ports (CROC_PORTS in compose.yml).
# Bytes only: no rule records an address. The table outlives this container,
# so a redeploy keeps the count; a reboot starts it again from zero.
# shortcut: the ports are fixed when the table is created; after a CROC_PORTS
# change, run `nft delete table inet crocapp_status` on the host once.
counter() {
  nft list table inet crocapp_status > /dev/null 2>&1 || nft -f - << 'EOF'
table inet crocapp_status {
	counter relayed {}
	chain output {
		type filter hook output priority 0; policy accept;
		tcp sport 9009-9017 counter name relayed
	}
}
EOF
}

# Reads and zeroes the counter in one step, so no byte is counted twice.
sample() {
  bytes=$(nft -j reset counter inet crocapp_status relayed \
    | jq -e '[.nftables[].counter? | select(.) | .bytes][0]')
  now=$(date +%s)
  echo "$now $bytes" >> "$samples"
  awk -v cut=$((now - 30 * 86400)) '$1 >= cut' "$samples" > "$samples.new"
  mv "$samples.new" "$samples"
}

v3() { curl -sSf --max-time 30 -H "Authorization: Bearer $HETRIX_API_KEY" "$@"; }

# v2 answers 200 with {"status":"ERROR"} on failure.
v2() {
  out=$(curl -sSf --max-time 30 -H 'Content-Type: application/json' -d @- \
    "https://api.hetrixtools.com/v2/$HETRIX_API_KEY/$1/")
  echo "$out" | jq -e '.status == "SUCCESS"' > /dev/null || {
    echo "v2 $1: $out" >&2
    return 1
  }
}

# Size in decimal units, as Finder and the app write them.
size() {
  awk -v b="$1" 'BEGIN {
    if (b >= 1e12) printf "%.1f TB", b / 1e12
    else if (b >= 1e9) printf "%.1f GB", b / 1e9
    else if (b >= 1e6) printf "%.0f MB", b / 1e6
    else printf "less than 1 MB"
  }'
}

# "a", "a and b", "a, b and c", from one name per line.
names() {
  awk 'NF { n[++c] = $0 }
    END { for (i = 1; i <= c; i++) printf "%s%s", n[i], (i == c ? "" : i == c - 1 ? " and " : ", ") }'
}

managed() {
  v3 "$api3/uptime-monitors?per_page=200&category=croc%20public%20relay%20pool" \
    | jq -c --arg c "$owned" '[.monitors[] | select(.category | contains($c))]'
}

sync_page() {
  # croc's directory: the v=croc1 TXT record, maybe split into 255-byte strings.
  txt=$(dig +short TXT relays.getcroc.com | { grep '^"v=croc1;' || true; } | sed 's/" "//g; s/"//g')
  case $txt in
    'v=croc1;'*) ;;
    *)
      echo "unexpected relays.getcroc.com record: $txt" >&2
      return 1
      ;;
  esac
  pool=$(echo "$txt" | tr ';' '\n' | sed -n 's/^relays=//p' | tr ',' '\n')
  # Never act on an empty or malformed list: that would delete every monitor.
  [ -n "$pool" ] || {
    echo "no relays in: $txt" >&2
    return 1
  }
  if echo "$pool" | grep -vE '^[a-z0-9.-]+:[0-9]+$' > /dev/null; then
    echo "malformed relay in: $txt" >&2
    return 1
  fi
  others=$(echo "$pool" | grep -v "^$self:" || true)

  have=$(managed)
  for relay in $others; do
    host=${relay%:*} port=${relay##*:}
    echo "$have" | jq -e --arg h "$host" --arg p "$port" \
      'any(.[]; .name == $h and (.port | tostring) == $p)' > /dev/null && continue
    case $host in
      *.getcroc.com) category="3 $owned - run by the croc project" ;;
      *) category="4 $owned - run by others" ;;
    esac
    # The same check as the four getcroc.com monitors set up by hand.
    jq -n --arg n "$host" --arg p "$port" --arg c "$category" '{
      Type: 2, Name: $n, Target: $n, Port: $p, Timeout: 10, Frequency: 5,
      FailsBeforeAlert: 3, FailedLocations: "", ContactList: "", Category: $c,
      AlertAfter: "", RepeatTimes: "", RepeatEvery: "", Public: true,
      ShowTarget: true, VerSSLCert: false, VerSSLHost: false,
      Locations: {nyc: false, sfo: true, dal: false, ams: false, lon: false,
        fra: true, sgp: true, syd: true, sao: false, tok: false, mba: false,
        waw: false},
      DomainExpiryReminder: "0", NSChangeAlert: "0"}' | v2 uptime/add
    echo "added a monitor for $relay"
  done

  # A relay croc dropped loses its monitor.
  have=$(managed)
  for id in $(echo "$have" | jq -r --arg pool "$others" --arg s "$self" \
    '($pool | split("\n")) as $p | .[] | select(.name | startswith($s) | not)
      | select((.name + ":" + (.port | tostring)) as $r | $p | index($r) | not) | .id'); do
    jq -n --arg m "$id" '[$m]' | v3 -X DELETE -H 'Content-Type: application/json' -d @- "$api3/status-pages/$page/monitors" > /dev/null
    jq -n --arg m "$id" '{MID: $m}' | v2 uptime/delete
    echo "deleted monitor $id"
  done

  have=$(managed)
  missing=$(v3 "$api3/status-pages?per_page=100" | jq -c --arg p "$page" --argjson have "$have" \
    '(.status_pages[] | select(.id == $p) | .monitors) as $on | [$have[].id | select(. as $m | $on | index($m) | not)]')
  if [ "$missing" != '[]' ]; then
    echo "$missing" | v3 -X POST -H 'Content-Type: application/json' -d @- "$api3/status-pages/$page/monitors" > /dev/null
    echo "put $missing on the status page"
  fi

  now=$(date +%s)
  day=$(awk -v cut=$((now - 86400)) '$1 > cut { s += $2 } END { printf "%.0f", s }' "$samples")
  all=$(awk '{ s += $2 } END { printf "%.0f", s }' "$samples")
  first=$(head -n 1 "$samples" | cut -d ' ' -f 1)
  if [ $((now - first)) -ge $((30 * 86400 - 3600)) ]; then
    span='in the last 30 days'
  else
    span="since $(date -u -d "@$first" '+%d %B %Y' | sed 's/^0//')"
  fi
  nl='\n' # v2 turns a literal backslash-n into a line break, and escapes HTML
  count=$(echo "$pool" | wc -l | tr -d ' ')
  croc=$(echo "$others" | sed -n 's/:[0-9]*$//; /\.getcroc\.com$/p' | names)
  rest=$(echo "$others" | sed -n 's/:[0-9]*$//; /\.getcroc\.com$/!p' | names)

  if echo "$pool" | grep "^$self:" > /dev/null; then
    intro="$self is a public croc relay run by CrocApp, one of the $count relays in croc's public list."
  else
    intro="$self is a croc relay run by CrocApp. croc's public list does not include it right now, so only devices set to use it reach it."
  fi
  body="$intro It relayed $(size "$day") in the last 24 hours and $(size "$all") $span. Only bytes are counted, never who sent them.$nl$nl"
  body="${body}The other relays come from croc's public list, and this page follows that list within an hour."
  [ -z "$croc" ] || body="$body The croc project runs $croc."
  [ -z "$rest" ] || body="$body Others run $rest."
  body="$body CrocApp only checks them from outside and is not affiliated with croc or with them.$nl$nl"
  body="${body}Each check opens a TCP connection to the relay's port (every minute for CrocApp's relay, every 5 minutes for the others) from four locations. The website checks load crocapp.dev and its docs. Updated $(date -u '+%H:%M UTC, %d %B %Y' | sed 's/, 0/, /')."

  jq -n --arg b "$body" '{Title: "What this page shows", Body: $b, Color: "none", Affected: []}' \
    | v2 "announcement/$page/set"
  echo "page updated: $(size "$day") in 24 h, $(size "$all") $span, $count relays"
}

# shellcheck source=/dev/null
. /run/crocapp/status.env
: "${HETRIX_API_KEY:?set it in /etc/crocapp/status.env on the host}"
if [ "${1-}" = sync ]; then
  sync_page
  exit
fi
counter
while :; do
  sample # before the sync, so a failed sync loses no bytes
  sh "$0" sync || echo "sync failed; the next try is in an hour" >&2
  sleep 3600
done
