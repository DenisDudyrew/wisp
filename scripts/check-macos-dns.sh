#!/bin/bash
# Manual acceptance only. Never called by Smart Engine or at application startup.
set -euo pipefail

case "${1:-}" in
  connected|disconnected) state=$1 ;;
  *) echo "Usage: $0 connected|disconnected" >&2; exit 2 ;;
esac

key=State:/Network/Service/com.denisdudyrew.wisp.tunnel/DNS
service=$(printf 'show %s\n' "$key" | /usr/sbin/scutil)
resolvers=$(/usr/sbin/scutil --dns)
if [[ "$state" == disconnected ]]; then
    if grep -Fq '172.19.0.2' <<< "$service"; then
        echo 'Wisp DNS service still present' >&2
        exit 1
    fi
    echo 'Wisp DNS service removed'
    /usr/bin/dscacheutil -q host -a name www.apple.com | grep -q 'ip_address:'
    echo 'System name resolution OK'
    exit 0
fi

grep -Fq '172.19.0.2' <<< "$service" || { echo 'Missing Wisp DNS service' >&2; exit 1; }
grep -Eq 'nameserver\[[0-9]+\] : 172\.19\.0\.2$' <<< "$resolvers" || { echo 'Missing tunnel resolver' >&2; exit 1; }
/sbin/route -n get 172.19.0.2 | grep -Eq 'interface: utun9$' || { echo 'Wrong DNS route' >&2; exit 1; }

for name in www.youtube.com youtube.com m.youtube.com i.ytimg.com youtubei.googleapis.com; do
    /usr/bin/dscacheutil -q host -a name "$name" | grep -q 'ip_address:' || { echo "DNS failed: $name" >&2; exit 1; }
    echo "DNS OK: $name"
done

for page in 'https://www.youtube.com/' 'https://www.youtube.com/watch?v=dQw4w9WgXcQ'; do
    status=$(/usr/bin/curl -q -sS --max-time 20 --noproxy '*' -o /dev/null -w '%{http_code}' "$page")
    echo "HTTP $status $page"
    [[ "$status" == 200 ]] || exit 1
done
echo 'Check the feed and actual video playback in the browser separately.'
