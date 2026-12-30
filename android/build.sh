#!/bin/zsh
# Tests and builds Drift.apk in ~/Library/Caches/drift-build, then installs it on any phone connected over USB.
set -e
cd "${0:A:h}"
export JAVA_HOME=$(brew --prefix openjdk@17)/libexec/openjdk.jdk/Contents/Home
SDK=$(brew --prefix)/share/android-commandlinetools
[[ -f local.properties ]] || echo "sdk.dir=$SDK" > local.properties
./gradlew -q --project-cache-dir ~/Library/Caches/drift-build/gradle testDebugUnitTest assembleDebug
APK=~/Library/Caches/drift-build/Drift.apk
cp ~/Library/Caches/drift-build/android/app/outputs/apk/debug/app-debug.apk $APK
echo "Built $APK"
for d in $($SDK/platform-tools/adb devices | awk 'NR>1 && $2=="device" {print $1}'); do
  echo "Installing on $d"; $SDK/platform-tools/adb -s $d install -r $APK
done
