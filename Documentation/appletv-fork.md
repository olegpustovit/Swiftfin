# Apple TV Fork: Scope, Plan, and Status

This fork of Swiftfin (`appletv-native` branch) focuses on making the tvOS app feel like a first-party Apple TV app.

## Scope

| # | Area | Problem | Plan | Status |
|---|------|---------|------|--------|
| 1 | Player | The custom SwiftUI overlay differs from the system player (transport bar, info panel, scrubbing, menus). | Host the system `AVPlayerViewController` on top of the existing `AVMediaPlayer` engine and `MediaSession` (`Swiftfin tvOS/Views/VideoPlayer/NativeVideoPlayer.swift`). AVPlayer is now the tvOS default; the native interface can be turned off in Settings → Video Player. | Done |
| 2 | Subtitles | System subtitle menus only see tracks inside the current stream; Jellyfin often needs a new stream (burn-in, HLS WebVTT, external files). | A Jellyfin-backed **Subtitles** transport bar menu lists every server track (forced/external/codec detail) and uses the same selection logic as the custom player, including server rebuilds. System subtitle UI is hidden to avoid duplicate menus. | Done |
| 3 | Audio | Same as subtitles for audio tracks. | Jellyfin-backed **Audio** menu; system Audio menu selections are synced back to the session. | Done |
| 4 | Quality | No way to change bitrate/version/resolution in the system UI. | **Quality** menu (version, bitrate, max resolution). | Done |
| 5 | Chapters | — | Native chapter markers (`navigationMarkerGroups`) with chapter thumbnails. | Done |
| 6 | Intros / credits | — | System contextual actions: **Skip Intro**, **Skip Credits**, **Next Episode** (last 30 s or credits). | Done |
| 7 | Info panel | — | Title, description (HTML-free), artwork; **Episodes** tab to jump within the season. | Done |
| 8 | Playback state | System UI drives `AVPlayer` directly, bypassing the session. | Forward play/pause, speed (`defaultRate`), and scrubbing to `MediaSession` so progress reporting, resume, and Now Playing stay correct. | Done |
| 9 | Autoplay | Next episode could start paused (end-of-item pause raced the queue advance). | `MediaSession.ended` resets the requested status to playing before advancing. | Done |
| 10 | Seasons (#2388) | Shows with > 20 seasons were truncated. | Season group page size 100. | Done |
| 11 | Overviews (#1537) | Raw HTML tags/entities in descriptions. | Lightweight HTML → `AttributedString` parser (bold/italic, entities, line breaks) without WebKit. | Done |
| 12 | mpv TrueHD (#2443) | Apple TV HD / 4K (1st gen) stall on TrueHD. | Do not advertise TrueHD to mpv on A8/A10X; the server transcodes instead. | Done |
| 13 | Performance | Large PNG encodes for system artwork. | JPEG artwork for `externalMetadata`. | Done |
| 14 | Signing | Upstream ships without a team. | `XcodeConfig/DevelopmentTeam.xcconfig` (git-ignored) sets the team and bundle ID; `Scripts/install-appletv.sh` builds, signs, installs, and launches on a paired Apple TV. | Done |

### Out of scope (follow-ups)

- Top Shelf extension (needs an App Group shared with the main app).
- Picture in Picture from the native player (disabled to keep the session lifecycle simple).
- Trickplay thumbnails while scrubbing in the native player (AVKit only uses HLS I-frame playlists, which Jellyfin does not produce).

## Subtitles in the native player

Every library file here is MKV, so `AVPlayer` always plays an HLS remux. Jellyfin's HLS subtitle renditions
do not work for that:

- The first request for a subtitle extracts it from the whole file, which takes minutes on a large movie.
  A rendition selected in `AVPlayer` drains the buffer and stalls, and an item that starts with one selected
  may never become playable.
- The server writes `X-TIMESTAMP-MAP=MPEGTS:900000` into HLS WebVTT while its fMP4 segments (HEVC) start at 0,
  so cues show 10 seconds late.

So text subtitles are never part of the stream. The device profile asks for external WebVTT
(`.../Subtitles/<index>/0/Stream.vtt`), `ExternalSubtitlePresentation` loads and times it beside playback, and
`ExternalSubtitleOverlay` draws the current cue in `AVPlayerViewController.contentOverlayView`. Playback never
waits for subtitles, and changing them does not replace the stream.

## Testing

`Tools/Screenshots/Tests/NativePlaybackTests.swift` drives the app with the Siri Remote on the tvOS Simulator and uses the Jellyfin `/Sessions` API to check what is actually playing:

- start playback, play/pause from the remote
- switch subtitles (incl. server rebuild) and audio (Japanese 5.1 AC3 → server rebuild), keep position and other selection
- subtitles off
- leave with Menu: playback stops, resume position saved
- episodes: **Next Episode** contextual action advances the queue

The playback reliability tests do not trust the server's reports. Test movies encode the frame number at the
top of the picture and every subtitle cue says when it starts, so the tests read both from the screen (the cue
through the `externalSubtitleText` accessibility identifier):

- switching subtitles while the server needs 90 s for them: the picture keeps advancing
- switching audio then: playback resumes within 15 s near the old position
- HEVC cues appear within 0.5 s of their time, also after a seek and an audio switch
- 20 rapid track changes end on the last choice
- forced, full, and external tracks show their own text; off hides it

`Tools/subtitle_proxy.py` sits between the app and the server and holds or fails subtitle responses, standing
in for the extraction of a large file. It passes everything else through and logs nothing.

The movies are **Sync HEVC** (fMP4) and **Sync AVC** (TS): 8 minutes, English AAC and French AC-3 audio,
forced and full English plus Spanish SRT, and an external German `.srt`.

Run against the local test server (`make setup` creates it in `.testserver/`; run it again after pulling to
add new test media):

```sh
make test            # all native player UI tests
make test-playback   # only the playback reliability tests
```

Both start the proxy on port 8097 and remove the app from the simulator first, so it signs in through the proxy.

## Quick start (macOS)

```sh
git clone https://github.com/olegpustovit/Swiftfin.git && cd Swiftfin
make setup   # Xcode license/first launch, tvOS platform + Simulator, swiftformat/swiftlint, Jellyfin test server
make run     # start the test server, build, and launch the app in the Apple TV Simulator
```

Requires Xcode from the App Store. `make setup` downloads the tvOS platform (several GB) if it is missing,
and a portable Jellyfin server + jellyfin-ffmpeg into `.testserver/`, generates test media
(multi-audio/subtitle/chapter movie, HEVC movie, three-episode show), and creates libraries and users.

In the app, connect to `http://localhost:8096` and sign in as `demo` (no password). The admin account is `tester` / `tester`
(web UI at http://localhost:8096).

| Command | What it does |
|---|---|
| `make setup` | One-time toolchain, simulator, and test server setup (safe to re-run) |
| `make run` | Start the server, build Debug, install and launch in the "Swiftfin Apple TV" simulator |
| `make test` | Native player UI tests (`NativePlaybackTests`) |
| `make test-playback` | Only the slow-subtitle, timing, and track switching tests |
| `make device` | Build Release, sign, install, and launch on a paired Apple TV |
| `make testflight` | Archive and upload a build to TestFlight |
| `make server` / `server-stop` / `server-status` / `server-reset` | Manage the test server |
| `make help` | List all commands |

## Installing on your Apple TV

The fork builds as **Swiftfin X** (`com.microapps.swiftfinx`, team `7ZH3FYV964`), set in `XcodeConfig/Shared.xcconfig`.
To build under another team, create the git-ignored `XcodeConfig/DevelopmentTeam.xcconfig`:

```
DEVELOPMENT_TEAM = ABCDE12345
PRODUCT_BUNDLE_IDENTIFIER = com.example.swiftfinx
```

1. On the Apple TV: Settings → Remotes and Devices → Remote App and Devices.
2. In Xcode: Window → Devices and Simulators → pair the Apple TV (enter the code shown on the TV).
3. Run `make device`.

## TestFlight

`make testflight` archives a Release build (build number = timestamp) and uploads it to App Store Connect.
It signs in with the Apple ID in Xcode → Settings → Accounts, or an API key via `ASC_KEY_ID` + `ASC_ISSUER_ID`.
The app record (tvOS, bundle ID `com.microapps.swiftfinx`) must exist in App Store Connect.
