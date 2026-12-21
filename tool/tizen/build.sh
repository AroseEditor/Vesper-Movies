#!/usr/bin/env bash
set -euo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
TOOLS="${VYSE_TIZEN_TOOLS:-$HOME/.cache/vesper-movies-tizen}"
STAGES="${VYSE_TIZEN_STAGE:-$TOOLS/stage}"
export PATH="$TOOLS/flutter-tizen/bin:$PATH:$HOME/tizen-studio/tools/ide/bin"
PROFILE="vesper-movies"
PASSWORD="vesper-movies-ci"

apis=("$@")
[ ${
version="$(sed -n 's/^version: *\([0-9][0-9.]*\).*/\1/p' "$REPO/pubspec.yaml" | head -n1)"
out="$REPO/build/tizen"
mkdir -p "$out"

native="$TOOLS/native-libs"
bash "$REPO/tool/tizen/native.sh" "$native"

for api in "${apis[@]}"; do
  echo "== Tizen $api"
  stage="$STAGES/$api"
  python3 "$REPO/tool/tizen/stage.py" --api "$api" --out "$stage" --native "$native"
  rm -rf "$stage/build/tizen/tpk"
  (cd "$stage" && flutter-tizen pub get)
  dbus-run-session -- bash -c "
    set -e
    echo '$PASSWORD' | gnome-keyring-daemon --unlock >/dev/null
    cd '$stage'
    flutter-tizen build tpk --release --device-profile tv --security-profile '$PROFILE' --dart-define=VYSE_TIZEN=true --dart-define=VYSE_TIZEN_API=$api
  "
  made=("$stage"/build/tizen/tpk/*.tpk)
  if [ ! -f "${made[0]}" ]; then
    echo "no package in $stage/build/tizen/tpk"
    exit 1
  fi
  name="Vesper_Movies_$version-tizen$api.tpk"
  cp "${made[0]}" "$out/$name"
  python3 "$REPO/tool/tizen/look_inside.py" "$out/$name" --api "$api"
done

ls -l "$out"/*.tpk
