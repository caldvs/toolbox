#!/bin/bash
# Publishes a new version that installed copies pick up through Sparkle.
#   scripts/release.sh 0.2.0 notes.md
# Bumps the version, builds and signs Toolbox.app, zips it, signs the zip with the Sparkle key
# in your keychain (made once with generate_keys), creates the GitHub release with the zip,
# then adds the version to appcast.xml on main, which is the feed the app checks.
# Needs a clean working tree, gh signed in, and the Sparkle tools from `swift package resolve`.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=${1:?usage: scripts/release.sh VERSION NOTES.md}
NOTES=${2:?usage: scripts/release.sh VERSION NOTES.md}
REPO=caldvs/toolbox
PLIST=Resources/Info.plist
BIN=.build/artifacts/sparkle/Sparkle/bin
ZIP=build/release/Toolbox-$VERSION.zip
TAG=v$VERSION

[ -f "$NOTES" ] || { echo "No notes file at $NOTES"; exit 1; }
[ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "Commit or stash your changes first."; exit 1; }
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null && { echo "$TAG already exists."; exit 1; }
[ -x "$BIN/sign_update" ] || swift package resolve

# 1. Version: the short version is what people see; the build number only goes up.
BUILD=$(( $(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$PLIST") + 1 ))
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $BUILD" "$PLIST"
git commit -q -m "Version $VERSION" "$PLIST"

# 2. Build, zip, sign the zip for Sparkle.
./scripts/build-app.sh
mkdir -p build/release
rm -f "$ZIP"
ditto -c -k --keepParent build/Toolbox.app "$ZIP"
SIGNATURE=$("$BIN/sign_update" "$ZIP")   # sparkle:edSignature="…" length="…"

# 3. The release (tag on the version commit) with the zip attached, so the download exists
#    before the feed points at it.
git push -q origin main
gh release create "$TAG" "$ZIP" -R "$REPO" --target "$(git rev-parse HEAD)" \
    --title "Toolbox $VERSION" --notes-file "$NOTES"
git fetch -q --tags origin

# 4. The feed: newest item first.
URL="https://github.com/$REPO/releases/download/$TAG/Toolbox-$VERSION.zip"
python3 - "$VERSION" "$BUILD" "$URL" "$SIGNATURE" "$NOTES" <<'PY'
import sys, html, os, email.utils
version, build, url, signature, notes = sys.argv[1:]
path = "appcast.xml"
if not os.path.exists(path):
    open(path, "w").write('<?xml version="1.0" encoding="utf-8"?>\n'
        '<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">\n'
        '  <channel>\n    <title>Toolbox</title>\n  </channel>\n</rss>\n')
lines = [l.rstrip() for l in open(notes).read().strip().splitlines()]
parts, items = [], []
for l in lines + [""]:
    if l.startswith(("- ", "* ")):
        items.append(f"<li>{html.escape(l[2:])}</li>")
        continue
    if items:
        parts.append("<ul>" + "".join(items) + "</ul>"); items = []
    if l:
        parts.append(f"<p>{html.escape(l)}</p>")
item = f"""    <item>
      <title>Toolbox {version}</title>
      <pubDate>{email.utils.formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{build}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <description><![CDATA[{"".join(parts)}]]></description>
      <enclosure url="{url}" type="application/octet-stream" {signature} />
    </item>
"""
s = open(path).read()
anchor = "  </channel>" if "<item>" not in s else "    <item>"
i = s.index(anchor)
open(path, "w").write(s[:i] + item + s[i:])
PY
git add appcast.xml
git commit -q -m "Appcast: Toolbox $VERSION"
git push -q origin main
echo "Released Toolbox $VERSION (build $BUILD): installed copies will offer it on their next check."
