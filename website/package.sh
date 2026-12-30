#!/bin/zsh
# Builds both apps and puts them in downloads/ for the website, then updates the sizes shown on the page.
set -e
cd "${0:A:h}"
V=1.0
CACHE=~/Library/Caches/drift-build
export JAVA_HOME=$(brew --prefix openjdk@17)/libexec/openjdk.jdk/Contents/Home
mkdir -p downloads

../mac/build.sh
rm -rf $CACHE/dmg; mkdir -p $CACHE/dmg
ditto $CACHE/Drift.app $CACHE/dmg/Drift.app
ln -s /Applications $CACHE/dmg/Applications
hdiutil create -quiet -ov -volname Drift -srcfolder $CACHE/dmg -format UDZO $CACHE/Drift.dmg
cp $CACHE/Drift.dmg downloads/Drift-$V.dmg

(cd ../android && ./gradlew -q --project-cache-dir $CACHE/gradle testReleaseUnitTest assembleRelease)
cp $CACHE/android/app/outputs/apk/release/app-release.apk downloads/Drift-$V.apk

for f in dmg apk; do
  mb=$(( $(stat -f %z downloads/Drift-$V.$f) / 1000000.0 ))
  perl -pi -e "s|(<span data-size=\"$f\">)[^<]*|\${1}$(printf %.1f $mb) MB|g" index.html
done
(cd downloads && shasum -a 256 Drift-$V.* > checksums.txt)
ls -l downloads
