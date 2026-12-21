#!/usr/bin/env bash
set -euo pipefail

APP="${1:?give the path of Runner.app}"
runtimes=0
helpers=0
torrent=""
usenet=""
while IFS= read -r -d '' f; do
  case "$(file -b "$f")" in *Mach-O*) ;; *) continue ;; esac
  symbols="$(nm -a "$f" 2>/dev/null || true)"
  r=$(grep -c ' __rt0_arm64_ios_lib$' <<<"$symbols" || true)
  h=$(grep -c ' T _x_cgo_init$' <<<"$symbols" || true)
  if [ "$r" -gt 0 ] || [ "$h" -gt 0 ]; then
    echo "Go in ${f#"$APP/"}: $r runtime start(s), $h thread helper(s)"
  fi
  runtimes=$((runtimes + r))
  helpers=$((helpers + h))
  if grep -q ' T _TorrServerStart$' <<<"$symbols"; then torrent="${f#"$APP/"}"; fi
  if grep -q ' T _VyseUsenetStart$' <<<"$symbols"; then usenet="${f#"$APP/"}"; fi
done < <(find "$APP" -type f -print0)

echo "Go runtimes in the app: $runtimes (thread helpers: $helpers)"
echo "torrent engine: ${torrent:-MISSING}; Usenet engine: ${usenet:-MISSING}"
if [ "$runtimes" -ne 1 ] || [ "$helpers" -gt 1 ]; then
  echo "::error::The app must hold exactly one Go runtime (found $runtimes, with $helpers thread helpers): two crash it at launch. Both engines belong in one Go library (packages/vyse_usenet/apple)."
  exit 1
fi
if [ -z "$torrent" ] || [ -z "$usenet" ]; then
  echo "::error::An engine is missing from the app (torrent: ${torrent:-no}, Usenet: ${usenet:-no})."
  exit 1
fi
if [ "$torrent" != "$usenet" ]; then
  echo "::error::The two engines are in different files ($torrent, $usenet): they must be one Go library."
  exit 1
fi
echo "One Go runtime, both engines in $torrent."
