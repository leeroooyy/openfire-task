#!/bin/bash
set -euo pipefail

WORK=/tmp/openfire-build
GH_API="https://api.github.com/repos/igniterealtime/Openfire/releases?per_page=100"
mkdir -p "$WORK"
get() { curl --proto '=https' -fsSL --retry 5 "$1" -o "$2"; }

get "$GH_API" "$WORK/releases.json"
TAG="$(jq -r '
  [ .[] | select(.draft == false and .prerelease == false)
        | select(.tag_name | test("^v?[0-9]+\\.[0-9]+\\.[0-9]+$")) | .tag_name ]
  | sort_by(sub("^v"; "") | split(".") | map(tonumber)) | last // empty' "$WORK/releases.json")"
[[ -n "$TAG" ]] || { echo "Stable Openfire release not found"; exit 1; }
OPENFIRE_VERSION="${TAG#v}"
ASSET="openfire_${OPENFIRE_VERSION//./_}.tar.gz"
read -r OF_URL OF_SHA < <(jq -r --arg t "$TAG" --arg a "$ASSET" '
  .[] | select(.tag_name == $t) | .assets[] | select(.name == $a)
  | "\(.browser_download_url) \(.digest // "" | sub("^sha256:"; ""))"' "$WORK/releases.json") || true
[[ -n "${OF_URL:-}" ]] || { echo "$ASSET not found in release $TAG"; exit 1; }
[[ -n "${OF_SHA:-}" ]] || { echo "SHA256 for $ASSET is not published"; exit 1; }
echo "Latest stable Openfire: $OPENFIRE_VERSION"
get "$OF_URL" "$WORK/openfire.tar.gz"
echo "$OF_SHA  $WORK/openfire.tar.gz" | sha256sum -c -

rm -rf /opt/openfire
mkdir -p /opt/openfire
tar -xzf "$WORK/openfire.tar.gz" -C /opt/openfire --strip-components=1 --no-same-owner
[[ -f /opt/openfire/lib/startup.jar ]] || { echo "startup.jar not found in $ASSET"; exit 1; }

unzip -p /opt/openfire/lib/startup.jar org/jivesoftware/openfire/starter/ServerStarter.class > "$WORK/ServerStarter.class"
read -r B1 B2 < <(od -An -j6 -N2 -tu1 "$WORK/ServerStarter.class")
JAVA_MAJOR=$(( B1 * 256 + B2 - 44 ))
echo "Openfire $OPENFIRE_VERSION requires Java $JAVA_MAJOR"
if [[ "$JAVA_MAJOR" -lt 11 || "$JAVA_MAJOR" -gt 40 ]]; then echo "Unexpected Java version"; exit 1; fi

get "https://api.adoptium.net/v3/assets/latest/${JAVA_MAJOR}/hotspot?architecture=x64&image_type=jre&os=linux&vendor=eclipse" "$WORK/jre.json"
JRE_RELEASE="$(jq -r '.[0].release_name // empty' "$WORK/jre.json")"
[[ -n "$JRE_RELEASE" ]] || { echo "Temurin JRE $JAVA_MAJOR not found"; exit 1; }
get "$(jq -r '.[0].binary.package.link' "$WORK/jre.json")" "$WORK/jre.tar.gz"
echo "$(jq -r '.[0].binary.package.checksum' "$WORK/jre.json")  $WORK/jre.tar.gz" | sha256sum -c -
JAVA_DIR="/opt/java/temurin-${JAVA_MAJOR}"
rm -rf "$JAVA_DIR"
mkdir -p "$JAVA_DIR"
tar -xzf "$WORK/jre.tar.gz" -C "$JAVA_DIR" --strip-components=1 --no-same-owner
ln -sfn "$JAVA_DIR" /opt/java/current
/opt/java/current/bin/java -version

cat > /opt/openfire/VERSION <<VER
OPENFIRE_VERSION=$OPENFIRE_VERSION
JAVA_VERSION=$JRE_RELEASE
VER
