# Drift

Tracks app use on one Mac and any number of Android devices, and reminds you while you're in a distracting app.

- `mac/`: SwiftUI app and sync hub. `./build.sh install` builds it and copies it to /Applications.
- `android/`: Kotlin app. `./build.sh` tests it, builds it, and installs it on phones connected over USB.
- `website/`: download page with install help. Open `index.html` to view it. `./build.sh` rebuilds the 3D scene from `src/`; `./package.sh` rebuilds both apps into `downloads/`.
- `shared/`: the distracting-app list and reminder test cases, used by both.

Mac checks: `cd mac && swift run --scratch-path ~/Library/Caches/drift-build/swift DriftChecks ../shared`

## How it works

- Phones find the Mac over Bonjour and sync every two minutes while in use, on port 47321. Data is encrypted with the pairing code. There is no cloud service.
- Reminders come at 5 and 10 minutes, then as a full-screen pause at 15 and every 5 minutes after. A five-minute break starts the count again.
- Your app choices and reminder settings are shared by all devices. The latest change wins.
- History is kept for 90 days. On the Mac it's in `~/Library/Application Support/Drift`.
- On the Mac, two minutes without input counts as away, unless a video is keeping the display on.

## Limits

- On Android, websites count as the browser itself, so YouTube in Chrome isn't seen as YouTube.
- Some Android apps, such as Settings, hide full-screen pauses for security.
- The Mac app isn't signed with an Apple developer certificate, so macOS may ask for permissions again after a rebuild.
