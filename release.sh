#!/bin/zsh
# Publishes a new version: friends' NotchIsland finds it within a day and updates itself (Sparkle).
#   ./release.sh 1.2 "Кот теперь …"     → bumps the version, builds, signs, commits, tags, pushes,
#                                         and creates a GitHub release with zip + dmg + appcast.xml
#   ./release.sh 1.2 "…" --dry          → everything up to dist/, nothing committed or published
# The update signing key lives in your login Keychain (Sparkle's generate_keys); never commit it.
set -e
cd "$(dirname "$0")"
VERSION=$1
NOTES=${2:-"Исправления и улучшения."}
DRY=${3:-}
[[ -z "$VERSION" ]] && { echo "usage: ./release.sh <version> [notes] [--dry]"; exit 1; }
if [[ "$DRY" != "--dry" ]]; then
    # New files count too: the build would have them, the tag wouldn't.
    [[ -z "$(git status --porcelain)" ]] || { echo "Сначала закоммить изменения."; exit 1; }
    git rev-parse "v$VERSION" >/dev/null 2>&1 && { echo "Версия $VERSION уже выпущена."; exit 1; }
fi

# Never publish a build whose tests fail (the same check CI runs on every push).
echo "Прогоняю тесты…"
swift test -q || { echo "Тесты не прошли — релиз отменён."; exit 1; }

REPO=$(git remote get-url origin | sed -E 's#.*github.com[:/](.*)\.git$#\1#; s#.*github.com[:/](.*)$#\1#')
PB=/usr/libexec/PlistBuddy
OLD_BUILD=$($PB -c "Print CFBundleVersion" Info.plist)
BUILD=$(( OLD_BUILD + 1 ))
# Until the release is committed, any exit (a failure, Ctrl-C, a dry run) puts Info.plist back as it was.
PLIST_BACKUP=$(mktemp)
cp Info.plist $PLIST_BACKUP
trap 'cp $PLIST_BACKUP Info.plist; rm -f $PLIST_BACKUP' EXIT
trap 'exit 1' INT TERM
$PB -c "Set CFBundleShortVersionString $VERSION" -c "Set CFBundleVersion $BUILD" Info.plist

./package.sh
ZIP=dist/NotchIsland-$VERSION.zip
rm -f $ZIP
ditto -c -k --sequesterRsrc --keepParent dist/NotchIsland.app $ZIP
SIGNATURE=$(.build/artifacts/sparkle/Sparkle/bin/sign_update $ZIP)   # sparkle:edSignature="…" length="…"
URL="https://github.com/$REPO/releases/download/v$VERSION/NotchIsland-$VERSION.zip"
# The notes are plain text inside HTML.
HTML_NOTES=${NOTES//&/&amp;}
HTML_NOTES=${HTML_NOTES//</&lt;}
HTML_NOTES=${HTML_NOTES//>/&gt;}
DATE=$(LC_ALL=en_US.UTF-8 date -u "+%a, %d %b %Y %H:%M:%S +0000")
cat > dist/appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>NotchIsland</title>
    <item>
      <title>NotchIsland $VERSION</title>
      <pubDate>$DATE</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <description><![CDATA[<p>${HTML_NOTES//$'\n'/<br>}</p>]]></description>
      <enclosure url="$URL" type="application/octet-stream" $SIGNATURE/>
    </item>
  </channel>
</rss>
XML
echo "Готово в dist/: $ZIP, NotchIsland.dmg, appcast.xml (версия $VERSION, сборка $BUILD)"

[[ "$DRY" == "--dry" ]] && exit 0
git commit -q -m "Release $VERSION" Info.plist
trap - EXIT INT TERM
rm -f $PLIST_BACKUP
git tag "v$VERSION"
git push -q && git push -q origin "v$VERSION"
gh release create "v$VERSION" "$ZIP" dist/NotchIsland.dmg dist/appcast.xml -R "$REPO" \
    --title "NotchIsland $VERSION" --notes "$NOTES" --latest
echo "Выпущено: https://github.com/$REPO/releases/tag/v$VERSION"
