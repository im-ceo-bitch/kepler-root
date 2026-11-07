# Spyder Music module inside Spyder Root

- Existing bundle id: `com.spyder.root`. No new app, no separate app icon or Apple account.
- iOS 26+ shows two native system tabs: `Root` and `Music`. On iOS 17–25 existing Root console remains unchanged. macOS console remains unchanged.
- Music tab is locally accessible even when owner Root console is locked. Never allow Music components to access `RootStore` secrets.
- Music contains `Слушать / Медиатека / Поиск`, using system segmented navigation.
- MP3, M4A, AAC, WAV, AIFF and CAF local import; HTTPS direct audio link import, only when downloading is allowed. YouTube video audio extraction is **not** implemented.
- Audio stored locally under app Documents/Audio; track metadata stored under Documents/music-library.json; no iCloud, share extension, or external accounts.
- Audio player stays owned by RootMusicWorkspace, not RootScene, so Root lock does not destroy playback.
- Background audio mode set on iOS.
- Existing Root code, App Store bundle ID, AppIcon, macOS build targets, Rust engine, chain endpoints, keys and CI workflows left unchanged.
- On iOS 26+ bottom player accessory uses native Liquid Glass APIs; full player uses native sheet. Exact custom drag-morphing from user-supplied video is not yet implemented.
- The Root unpacker requires the update ZIP to include project.yml and App/SpyderRootApp.swift.
