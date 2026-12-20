# WA Web: WhatsApp Web wrapper for iOS 13 / 14 / 15

UIKit + WKWebView app that loads `https://web.whatsapp.com` with a desktop Safari user agent,
a phone-sized single-pane layout, WebRTC permissions, and polyfills for older WebKit.

## Build (no Apple Developer account)

1. Create a GitHub repo and push this folder (keep `.github/workflows/build.yml` at the repo root).
2. Open **Actions → Build unsigned IPA → Run workflow** (or just push to `main`).
3. Download the artifacts:
   - `WhatsAppWrapper-ios14-ipa`: primary build (iPhone XS, iOS 14.5.1)
   - `WhatsAppWrapper-ios13-ipa`: deployment target 13.0
   - `WhatsAppWrapper-ios15-ipa`: deployment target 15.0
4. Install the `.ipa` with TrollStore (or sideload with AppSync Unified + Filza/ipainstaller). The IPA is intentionally unsigned.

Local build: `brew install xcodegen && xcodegen generate`, then open `WhatsAppWrapper.xcodeproj`.

## Layout

| File | Purpose |
|------|---------|
| `App/AppDelegate.swift` | Window setup (no scenes, so one code path for iOS 13-15), audio session for calls |
| `App/ViewController.swift` | WKWebView config, navigation/UI delegates, keyboard, back gesture |
| `App/Scripts.swift` | Polyfills (documentStart), viewport (documentStart), mobile CSS + single-pane controller (documentEnd) |
| `Supporting/Info.plist` | Camera, mic, photo library usage strings, audio background mode |
| `project.yml` | XcodeGen spec (deployment target overridden by CI matrix) |

## Per-OS differences

- iOS 15+: camera/mic are auto-granted for WhatsApp origins through `requestMediaCapturePermissionFor`.
- iOS 13/14: no such delegate exists, so WebKit shows its own permission prompt (the app also asks up front on first launch).
- All variants share one codebase; behavior branches only through `#available`.

## Tuning

WhatsApp's CSS class names are obfuscated and change. The layout script only relies on `#app`, `#side`, `#main`,
`header`, and ARIA roles. If a WhatsApp update breaks the phone layout, edit `Scripts.mobileLayout`.
Debug with Safari → Develop → [your device] (requires a debuggable build) or by iterating on the injected CSS in desktop Safari.

## Known limits

- WhatsApp Web may refuse or break on old WebKit (iOS 13/14) because it ships newer JS syntax that cannot be polyfilled.
- Voice/video calling in the browser depends on WhatsApp enabling it for your account and browser.
- No push notifications (WKWebView has no Web Push); blob downloads/"Save" of media may not work on iOS 13/14.
- Screen sharing (`getDisplayMedia`) does not exist on iOS.
