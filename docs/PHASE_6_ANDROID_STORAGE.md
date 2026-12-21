# Phase 6 — Android storage and folder selection

## Implemented

- [x] Keep active downloads in NightFlix-managed app storage (`Download/NightFlix`, with the existing app-private fallback).
- [x] Use Android Storage Access Framework (`ACTION_OPEN_DOCUMENT_TREE`) for a user-selected export folder.
- [x] Persist read/write URI permissions across app restarts.
- [x] Release the previous persisted folder permission when the user changes destinations.
- [x] Route the Android settings folder action to the native folder picker instead of the old placeholder response.
- [x] Expose Android platform and export-folder readiness in storage settings.
- [x] Export completed video files through `ContentResolver` / `DocumentsContract`, without broad storage permissions.
- [x] Validate that exports originate from completed video files inside NightFlix's managed download directory; clean up a partially created destination if copying fails.
- [x] Add an Android-only Export action to completed download rows.

## Verification

- [x] Code paths and method-channel wiring inspected in the repository.
- [ ] Flutter analysis and automated tests pass on the updated commit.
- [ ] Android APK build passes on the updated commit.
- [ ] Physical-device test: choose a folder, restart the app, export a completed video, and open it from the chosen folder.

## Notes

The selected folder is an **export destination**, not a replacement for the active download directory. Downloads remain in the app-managed NightFlix directory so queue recovery, playback, and library indexing continue to work consistently. The user can copy completed files to any folder Android exposes through the system picker.

Android 10+ scoped storage is handled through the Storage Access Framework; no broad `MANAGE_EXTERNAL_STORAGE` permission is requested. Physical-device validation is still required before declaring the whole phase fully verified.