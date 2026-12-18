# FastTime

A local screen recorder and media player for macOS 15 and later. Record Mac audio, add narration, and decide how to frame each click after you finish.

**[Download FastTime for Apple Silicon](https://github.com/bbehrman10/FastTimePlayer/releases/latest/download/FastTime-macOS-arm64.zip)** · [Release notes](https://github.com/bbehrman10/FastTimePlayer/releases/latest) · [Build from source](#build-and-verify)

Unzip the download, open **FastTime.app**, and choose **File → Try the Demo**. Press Space, watch the screen zoom in on each click, and drag the robot bubble to another corner. The bundled 12-second recording uses synthetic footage and sound. You can edit it without granting access to any devices.

The downloadable build is locally signed and has no Apple notarization. If macOS blocks the download from opening, you can [build it locally](#build-and-verify).

[Watch the 12-second demo](Mockups/Click-Zoom.mp4) · [See the editor](Mockups/Player.png)

![Rewind with its cassette, Pocket with a pixel cat, Signal with a live scope, and Lagoon with a glass fish](Mockups/Skins.png)

**Rewind** is the default. Click the palette or use the View menu to switch skins. To try the four skins side by side in a browser, download or clone the repository and open [Mockups/index.html](Mockups/index.html) locally. The browser version simulates recording. Use the Mac app for real capture.

## Record

1. Pick **Display**, **Window**, or **Area**. To select an area, drag a rectangle on one display. Escape cancels.
2. **System audio** starts on. In Window mode this becomes **App audio**, which can include sound from other windows of that app. [Apple explains how audio filtering works](https://developer.apple.com/videos/play/wwdc2022/10155/). FastTime excludes its own playback.
3. Turn on **Microphone**, **Webcam**, or **Click zoom** if you want them. The gear opens device, quality, cursor, countdown, and save settings.
4. Press **Record**. Allow Screen & System Audio Recording in **System Settings → Privacy & Security** when requested. If macOS asks you to reopen the app, do that before recording. Microphone and camera permission are requested when starting a take with those inputs enabled.
5. Watch the two audio meters. You can mute and unmute either input you started with. Use the recorder or the menu bar timer to pause, resume, or **Stop & save**. Closing the recorder hides its controls and leaves a running take active.

The default is H.264 MP4 at up to 1080p and 60 fps, with a three-second countdown. Try 30 fps for longer tutorials or when running another demanding app. Maximum resolution preserves the source aspect ratio. Small sources stay at their original size. Static screens can produce fewer frames.

## Edit and share

![FastTime's editor with a draggable webcam, four zoom points and the audio waveform](Mockups/Player.png)

* **Zoom** follows recorded clicks, pans between nearby actions, and eases out after a pause. Use the sidebar to adjust zoom and hold time or hide the ripple. To add a point to any video, pause it, press **+** next to **Zoom points**, then click a detail in the picture. Click a point on the waveform or in the list and press Delete to remove it.
* **Webcam** stays in place as the screen zooms. Drag the bubble, choose a corner, resize it, mirror it, or hide it. The separate camera movie retains its full rectangular frame.
* **Trim** by dragging the ends of the waveform or using **Set in** and **Set out**. **Export copy** writes a new MP4 with the selected trim and visible effects. For audio-only files, it writes an M4A. Volume and playback speed affect preview only.

**Share the exported copy.** The original in `~/Movies/FastTime` keeps the entire untrimmed screen and a stereo mix of the enabled audio inputs. The optional **Highlight clicks** setting draws permanent highlights into the original. Leave it off to use only the editable click ripple.

The adjacent `FastTime Edits/<original filename>/` directory holds `Edits.json` and, when enabled, `Webcam.mp4`. Click zoom stores click times and positions in the capture area. FastTime works locally and records no keystrokes. Keep the matching directory with the MP4 to preserve your edits. **Deleting the MP4 alone leaves the webcam file on disk.** For other media opened with ⌘O, export your edits before closing.

## Shortcuts

| Action | Keys |
| --- | --- |
| Show recorder or toggle compact controls | ⌘1 or ⌘2 |
| Open recordings, media, or settings | ⌘L, ⌘O, or ⌘, |
| Start, cancel countdown, or stop and save | ⌘R |
| Pause or resume recording | ⌘P |
| While another app is active, pause or resume / stop and save | ⌃⌥⌘P / ⌃⌥⌘R |
| Play or pause / jump five seconds | Space / ← or → |
| Undo an edit / export a copy | ⌘Z / ⌘E |

Global shortcuts register only while recording. The menu bar shows which ones are available.

## What the effects cost

During recording, click zoom saves points. FastTime renders the zoom during preview and export. Webcam adds a separate video encode, targeting 720p when supported. Its storage cost depends on the scene. The demo's camera file is about 0.94 MB, and its edit file is under 1 KB.

These are median export times from three runs per setting on the development Mac. Each run used the same 12-second 1920 × 1080, 60 fps clip with sound. The webcam input was a synthetic 1280 × 720, 30 fps movie.

| Export | Elapsed time |
| --- | ---: |
| Original, no effects or trim | 0.02 s |
| Four zoom points and ripples | 2.26 s |
| Zooms, ripples and webcam | 2.28 s |

The original can be copied without rendering. Timings vary with content and system load. Two other exports with both effects, run immediately after generating the footage, took 4.0 and 4.5 seconds. This test measures export time only. Live camera power use and microphone performance still need a real-device test.

## Build and verify

The app uses Swift, ScreenCaptureKit, AVFoundation, Core Image, AppKit, SwiftUI and a bundled WebKit interface. Building requires Xcode with the macOS 15 SDK or newer. From the project root, run

```sh
Scripts/build.sh
open dist/FastTime.app
```

The script builds for the current Mac's architecture and signs locally. Set `SIGN_IDENTITY` to use a specific certificate. The local build is ad hoc signed and has no Apple notarization. The app runs offline without Node, FFmpeg, or a virtual audio driver.

| Check | Command |
| --- | --- |
| Swift type checking | `Scripts/typecheck.sh` |
| Synthetic capture, sound, zoom, webcam, trim and playback | `Scripts/test-media.sh` |
| Compare three export configurations | `Scripts/test-media.sh --benchmark` |
| Check the built app and edit the bundled demo | `Scripts/smoke.sh` |
| Also capture only the app's test window and quiet chime on macOS 15.2+ | `Scripts/smoke.sh --own-window --own-audio` |

The optional browser checks need Node, `npm ci`, and `npx playwright install chromium`. Run `npm test` to exercise the controls and regenerate the comparison image. To recreate the synthetic demo, run `node Scripts/check.mjs --frames` followed by `Scripts/test-media.sh --example`. Generated test files go in `Tests/output/`.

The recorder skin assets are in [UI](UI). See the [Lagoon illustration prompt](Assets/Artwork.md) and [bundled font licenses](UI/fonts).
