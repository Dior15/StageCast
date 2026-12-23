# StageCast TV

**StageCast TV** is an Android TV / Google TV karaoke kiosk built with Flutter and native Kotlin. It turns any living-room TV into a standalone karaoke stage where you can stream YouTube karaoke tracks or regular songs, transpose pitch and tempo in real time, attenuate lead vocals, display word-synced karaoke lyrics, and let guests scan a QR code on their phones to search, queue, and control the stage over local Wi-Fi, with no guest app installation or external cloud backend required.

StageCast TV is specifically engineered to stay smooth and responsive on resource-constrained 4K Google TV dongles (Android 9+ / API 28+, 2 GB RAM, Mali-G31 GPU).

---

## Tech Stack, Frameworks & APIs

### Core Frameworks
- **Flutter & Dart** (`sdk: ^3.10.7`): 10-foot TV user interface, D-pad focus management, custom `ThemeExtension` theming, and application orchestration.
- **Riverpod** (`flutter_riverpod: ^2.6.1`): reactive state management across stage playback, queue, search, home shelves, settings, and the LAN server.
- **Native Android / Kotlin** (`minSdk = 28`, Java 17 target, core library desugaring): hardware video rendering, audio DSP pipeline, YouTube extraction, and low-latency soundboard playback.

### Media Playback & Audio DSP (Kotlin)
- **AndroidX Media3 ExoPlayer** (`1.11.1`: `media3-exoplayer`, `media3-ui`, `media3-datasource`): hardware-accelerated playback rendered directly to a native `SurfaceView` PlatformView (`com.stagecast.tv/karaoke_surface`) with a 32 MB `DefaultLoadControl` buffer cap.
- **`MergingMediaSource`**: merges adaptive video-only streams (capped at `<= 1080p` and `<= 30fps`) with the highest-bitrate default audio-only stream.
- **`SonicAudioProcessor`** (Media3 `DefaultAudioSink`): independent real-time pitch shifting (`-6` to `+6` semitones) and tempo scaling (`0.75x` to `1.25x`).
- **`VocalRemoverAudioProcessor`** (custom `BaseAudioProcessor`): 16-bit PCM stereo mid/side phase cancellation with a ~150 Hz single-pole low-pass filter to preserve kick/bass and ~5 ms volume smoothing.
- **`SilenceMonitorAudioProcessor`** (custom `BaseAudioProcessor`): pass-through RMS audio tap placed before vocal removal to detect sustained end-of-track silence (`< -45 dBFS` for 4.0 s in the final 20% of a track).
- **`AvSyncVideoRenderer`** (custom `MediaCodecVideoRenderer`): shifts video frame render timestamps by `-250 ms` to `+250 ms` to compensate for HDMI or Bluetooth audio latency.
- **Android `SoundPool`** (`SoundboardPlayer`): mixes low-latency party SFX (`applause`, `airhorn`, `cheer`, `drumroll`) over ExoPlayer without stealing audio focus, with bundled `.ogg` assets and synthesized PCM WAV fallbacks.

### YouTube Extraction & Lyrics APIs
- **NewPipeExtractor** (`v0.27.1`) + **OkHttp** (`4.12.0`): native YouTube search and stream/caption extraction running on a 2-thread Kotlin daemon pool over `MethodChannel("com.stagecast.tv/extractor")`.
- **LRCLIB API** (`https://lrclib.net/api/get`, `/api/v2/search`, `/api/get/{id}`): primary synced lyrics source; uses lightweight v2 metadata search hydrated by track ID and supports standard LRC, Enhanced LRC (`<mm:ss.xx>`), and `lyricsfile` YAML word-level timings.
- **YouTube Captions Fallback** (`HttpYouTubeCaptionsRepository`): downloads and parses YouTube subtitle tracks (`vtt`, `srt`, `srv3`, `json3`, `ttml`, timedtext `xml`) over allowlisted HTTPS YouTube/Google hosts (capped at 512 KB and 2,000 lines).

### Embedded LAN Server & Guest Web Remote
- **Shelf** (`shelf: ^1.4.2`, `shelf_router: ^1.1.4`, `shelf_web_socket: ^2.0.0`, `web_socket_channel: ^3.0.1`): embedded HTTP + WebSocket server running on the TV (default port `8080`).
  - `GET /`: serves `assets/web/remote.html`, a self-contained single-file HTML/CSS/JS app with zero external CDN dependencies.
  - `GET /api/search?q=<query>&karaoke=true|false`: proxies YouTube search to the TV's NewPipeExtractor.
  - `GET /api/singers`: returns saved singer profiles for autocomplete.
  - `GET /ws`: real-time bidirectional JSON control channel (`STATE_SYNC` from TV; `QUEUE_*`, `SET_PITCH`, `SET_TEMPO`, `TOGGLE_VOCAL_CUT`, `SET_VOCAL_VOLUME`, `TOGGLE_LYRICS`, `PLAYER_ACTION`, `PLAY_SFX` from phones).
- **LAN Discovery & QR**: `network_info_plus` (`^6.1.0`) with `NetworkInterface.list` Ethernet fallback, and `qr_flutter` (`^4.1.0`) for on-screen QR codes.

### Persistence & System Packages
- **Drift + SQLite** (`drift: ^2.22.0`, `sqlite3_flutter_libs: ^0.5.24`, `path_provider: ^2.1.5`): persists `singers`, `singer_song_prefs`, and `queue_items` in `stagecast.sqlite`.
- **Settings JSON**: persists app preferences in `stagecast_settings.json`.
- **Utilities**: `http: ^1.2.2`, `uuid: ^4.5.1`, `wakelock_plus: ^1.2.8`.

### Native Platform Channels
| Channel / View ID | Type | Purpose |
| --- | --- | --- |
| `com.stagecast.tv/player` | `MethodChannel` | Load streams, play/pause, seek, pitch, tempo, vocal cut/volume, lyrics tick rate, A/V sync offset, SFX, stop |
| `com.stagecast.tv/player_events` | `EventChannel` | Live playback state (200 ms cadence, 100 ms when lyrics are active) and `onSilenceDetected` events |
| `com.stagecast.tv/extractor` | `MethodChannel` | Background YouTube `search` and `resolveStreams` via NewPipeExtractor |
| `com.stagecast.tv/karaoke_surface` | `PlatformView` | Hardware `SurfaceView` bound directly to ExoPlayer |

---

## Functionality: What It Does & How It Works

### 1. Home Stage & Discovery Shelves
When idle (or minimized), the TV displays a 10-foot ambient stage with:
- **Guest Phone Remote Hero Card**: shows a scannable QR code, LAN URL (e.g. `http://192.168.x.x:8080`), and live connected phone count (or switches to **Solo TV Mode** if the remote server is turned off).
- **Karaoke Suggestions Shelf**: session-cached YouTube karaoke results (`Lyrics OFF` by default).
- **Songs Shelf**: session-cached official audio tracks (`Lyrics ON` by default, `Vocal Cut OFF`).
- **Recent Plays Shelf**: loaded from SQLite `singer_song_prefs`, showing recently sung tracks with saved singer and key badges.

### 2. YouTube Search & Dongle-Safe Stream Selection
- Searching in **Karaoke mode** appends `"karaoke"` to queries that do not already contain it; turning Karaoke mode **OFF** appends `"official audio"` unless another variant keyword (`lyrics`, `instrumental`, `music video`, etc.) is present.
- When a track loads, `NewPipeExtractorPlugin` fetches available adaptive video, audio, muxed, and subtitle streams.
- Dart's `selectDongleSafeStreams` filters video streams to `<= 1080p` and `<= 30fps`, prioritizes hardware-friendly codecs (**H.264 > VP9 > other non-AV1 > AV1**), and pairs the best video with the highest-bitrate default audio stream in Media3 `MergingMediaSource` (falling back to a compliant muxed stream if needed).
- Transient extraction failures are retried automatically (`RetryingStreamExtractor`), and expired/failed CDN streams during playback auto-retry up to 2 times and resume from the last known playback position.

### 3. Real-Time Audio DSP & A/V Sync
All DSP runs natively in Kotlin inside Media3's `DefaultAudioSink` pipeline (`SilenceMonitorAudioProcessor -> VocalRemoverAudioProcessor -> SonicAudioProcessor`):
- **Key (Pitch) Transposition (`-6` to `+6` semitones)**: applies exact musical pitch scaling using `2.0.pow(semitones / 12.0)`.
- **Tempo Speed (`0.75x` to `1.25x` in `0.05x` steps)**: adjusts playback speed independently of pitch.
- **Vocal Cut & Lead Vocal Volume (`0%` to `100%`)**: splits stereo PCM into mid `(L+R)/2` and side `(L-R)/2`, preserves mid frequencies below ~150 Hz via a single-pole low-pass filter so kick and bass stay punchy, attenuates the remaining mid-high vocals according to the target percentage (`0%` = full vocal cut, higher `%` = guide vocals), and applies side gain compensation (`1 + (sqrt(2) - 1) * (1 - v)`).
- **A/V Sync Offset (`-250 ms` to `+250 ms` in `25 ms` steps)**: adjusts video presentation timing relative to audio (`+ms` delays video for Bluetooth/HDMI speaker lag; `-ms` advances video).

### 4. Synced Karaoke Lyrics Overlay
- Toggling **Lyrics Display** queries **LRCLIB** (with a 30-entry LRU cache), preferring true word-synced timing over line-synced timing and using lightweight `/api/v2/search` metadata hydrated via `/api/get/{id}` when searching. If LRCLIB returns no lyrics, StageCast falls back to the video's **YouTube caption tracks** (preferring manual English captions).
- Supports three highlight styles configurable in Settings:
  - **Karaoke Sweep**: smooth left-to-right color wipe rendered at ~30 fps inside a `RepaintBoundary` using cached `TextPainter`s and hardware scissor `canvas.clipRect` (zero blur or `ShaderMask` overhead).
  - **Word Highlight**: highlights each word as it starts.
  - **Line Only**: highlights the entire active line.
- Displays a 3-dot visual countdown before the next vocal line during instrumental breaks, and stays synchronized with both tempo changes and A/V sync offset.

### 5. Queue Management, Singer Memory & Smart Transitions
- **Persistent Queue**: `queue_items` is persisted transactionally in SQLite so the Up Next queue survives app restarts.
- **Per-Singer Key/Tempo Recall**: every pitch, tempo, vocal cut, vocal volume, and lyrics change is saved per `(singer, videoId)` in `singer_song_prefs`. When that singer queues the same song again, their preferences are automatically restored.
- **Next-Track Preloading**: at 80% track progress, StageCast resolves the stream URLs for `queue[0]` in the background (cached up to 30 minutes) for near-instant song transitions.
- **Smart Outro Auto-Skip**: during the final 20% of tracks (`>= 15s`), if `SilenceMonitorAudioProcessor` detects 4.0 seconds of audio below `-45 dBFS` and another song is queued, a 5-second **UP NEXT** countdown banner slides in and automatically advances to the next track.

### 6. Minimized Player Mode
- Selecting **Minimize** during playback collapses the video surface and returns to the Home stage or Search modal while audio continues playing and a docked **Lyrics Bar** stays pinned at the bottom of the screen.
- Selecting **Maximize** (or pressing `BACK` when no modal is open) restores full-screen video playback.

### 7. Guest Phone Web Remote & Host PIN Lock
- Phones on the same Wi-Fi scan the TV's QR code to open the mobile web remote (`remote.html`).
- A WebSocket connection keeps every phone synced with live status, track info, progress bar, DSP settings, queue, and Host Lock state (with automatic exponential-backoff reconnection).
- **Host PIN Lock** lets the TV host set a 4-digit PIN that blocks guest phones from skipping the active song (`NEXT`) or deleting items from the queue (`QUEUE_REMOVE`).

### 8. Performance & Hardware Guardrails
- Never uses `BackdropFilter`, `ImageFilter.blur`, or `Opacity` over live video surfaces.
- Caps network thumbnail decoding at `cacheWidth: 320` and bounds Flutter's image cache to `50 MB` / `80` items.
- Applies 10-foot overscan safe-area padding (`48 dp` horizontal, `27 dp` vertical) and scales menus/HUD (`85%`–`120%`) without scaling the 1:1 native video surface.

---

## Button & Control Reference

### 1. TV Remote & Keyboard Controls

#### Active Playback (HUD Hidden)
| Button / Key | Action |
| --- | --- |
| `OK` / `Enter` / `Space` | Show Playback HUD (auto-hides after configured timeout, default 3s) |
| `▲` (D-pad Up) | Raise pitch `+1` semitone (shows toast) |
| `▼` (D-pad Down) | Lower pitch `-1` semitone (shows toast) |
| `◄` (D-pad Left) | Seek backward `-10s` (shows toast) |
| `►` (D-pad Right, short press) | Seek forward `+10s` (shows toast) |
| `►` (D-pad Right, long press `>= 450ms`) | Open **Stage Controls** side drawer on the Queue tab |
| `BACK` / `Escape` | Stop video and return to previous screen (Search or Home) |

#### Global Media & Shortcut Keys
| Button / Key | Action |
| --- | --- |
| `Play/Pause` (`MEDIA_PLAY_PAUSE`) | Show HUD if hidden during full-screen playback; otherwise toggle Play / Pause |
| `Rewind` (`MEDIA_REWIND`) | Seek backward `-10s` |
| `Fast Forward` (`MEDIA_FAST_FORWARD`) | Seek forward `+10s` |
| `Next Track` (`MEDIA_TRACK_NEXT`) | Skip to next queued song (or return to Home if queue is empty) |
| `Search` (`FIND` / `BROWSER_SEARCH`) | Open TV Search modal |
| `Menu` / `Info` / `Guide` | Open **Stage Controls** side drawer |
| `Settings` | Open **Settings** modal |

#### `BACK` / `Escape` Navigation Hierarchy
Pressing `BACK` closes one layer at a time in this order:
1. Active dialog (Track Action, Queue Item Menu, PIN Entry, Confirmation)
2. Settings Modal
3. TV Search Modal
4. Stage Controls Side Drawer
5. Minimized Player (restores full-screen video)
6. Visible Playback HUD (hides HUD while keeping video playing)
7. Active Playback with HUD hidden (stops playback and returns to Search or Home)
8. Idle Home Stage (double-press `BACK` within 2 seconds to exit the app)

#### Stepper Pill D-Pad Controls (`TvStepperPill`)
- **In horizontal rows (Playback HUD: Key, Tempo, Vocals)**:
  - `◄` / `►` moves focus between HUD buttons.
  - `OK` enters **Adjust Mode** (for `Vocals`, also turns Vocal Cut ON if it was OFF).
  - Inside Adjust Mode: `◄` / `►` steps value down/up, `▼` resets to default, and `OK` / `BACK` / `▲` exits Adjust Mode.
- **In vertical lists (Side Drawer & Settings)**:
  - `◄` / `►` adjusts the value immediately while focused.
  - `OK` resets the value to its default.
  - `▲` / `▼` moves focus to the previous/next control.

---

### 2. TV On-Screen UI Buttons

#### Home / Idle Stage (Top Bar & Shelves)
| Button / Control | Action |
| --- | --- |
| **Maximize** *(shown when player is minimized)* | Return to full-screen video playback |
| **Search YouTube** | Open the full-screen TV Search modal |
| **Refresh** | Reload Karaoke Suggestions and Songs shelves from YouTube |
| **Controls (N)** | Open the right-side **Stage Controls** drawer (shows queued song count) |
| **Settings** (gear icon) | Open the 2-pane **Settings** modal |
| **Shelf Video Card** *(Karaoke Suggestions / Songs / Recent Plays)* | Plays immediately if stage & queue are empty; otherwise opens the **Track Action Dialog** |

#### Track Action Dialog
| Button | Action |
| --- | --- |
| **Play Now** | Start playing the selected track immediately on the TV stage |
| **Add to Queue** | Append the track to the end of Up Next (or play immediately if idle from Search) |
| **Play Next** | Insert the track at the front of Up Next to play right after the current song |
| **Cancel** | Close the dialog without changes |

#### Playback HUD (Full-Screen Overlay)
**Top Bar:**
| Button | Action |
| --- | --- |
| **Minimize** | Collapse video to background audio + docked lyrics bar and return to Home/Search |
| **Search** | Open TV Search modal |
| **QR: ON / OFF** | Toggle the top-right corner QR badge when the HUD is hidden |

**Bottom Dock (Transport Row):**
| Button | Action |
| --- | --- |
| **Restart** | Seek to `00:00` and play from the beginning |
| **-10s** | Seek backward 10 seconds |
| **Play / Pause** | Toggle playback |
| **+10s** | Seek forward 10 seconds |
| **Next** *(or **Stage** when queue is empty)* | Skip to next queued song, or stop and return to Idle Home |

**Bottom Dock (Stage Strip):**
| Control | Action |
| --- | --- |
| **Key** stepper | Adjust pitch `-6` to `+6` semitones (`OK` to adjust, `▼` to reset to `0 st`) |
| **Tempo** stepper | Adjust speed `0.75x` to `1.25x` in `0.05x` steps (`▼` to reset to `1.00x`) |
| **Vocals** stepper | Enable Vocal Cut & step lead vocal volume `0%`–`100%` in `10%` steps (`▼` turns Vocal Cut OFF) |
| **Lyrics: ON / OFF** | Toggle the synced karaoke lyrics overlay |
| **Queue (N)** | Open the **Stage Controls** side drawer on the Queue tab |

#### Error Overlay
| Button | Action |
| --- | --- |
| **Retry** | Re-extract streams and retry playing the current track |
| **Skip Next** *(or **Back to Stage**)* | Advance to the next queued song or return to Idle Home |

#### Stage Controls Side Drawer (3 Tabs)
**Header:** **Settings** (gear icon) opens Settings modal; **Close** closes drawer.
**Tabs:** `Queue (N)` · `Key & Tempo` · `Audio & Sync` (`◄`/`►` switches tabs while focused on the tab strip).

- **Queue Tab**
  | Button / Control | Action |
  | --- | --- |
  | **Add Song** | Open TV Search modal |
  | **Clear** | Clear all songs from the Up Next queue |
  | **Queue Item Card** | Opens **Queue Item Menu**: **Play Now**, **Move Up**, **Move Down**, **Remove from Queue**, **Cancel** |

- **Key & Tempo Tab**
  | Button / Control | Action |
  | --- | --- |
  | **Key** stepper (`-1` / `+1`) | Direct `◄`/`►` semitone adjustment (`-6` to `+6`), `OK` resets to `0 st` |
  | **Tempo** stepper (`-0.05` / `+0.05`) | Direct `◄`/`►` tempo adjustment (`0.75x` to `1.25x`), `OK` resets to `1.00x` |
  | **Reset Key & Tempo** | Reset both pitch to `0 st` and tempo to `1.00x` |

- **Audio & Sync Tab**
  | Button / Control | Action |
  | --- | --- |
  | **Vocal Cut: ON / OFF** | Toggle center-channel vocal removal |
  | **Vocals** stepper (`-10%` / `+10%`) | Adjust lead vocal level (`0%` = full cut, up to `100%` = OFF); `OK` resets to `0%` or OFF |
  | **Lyrics Display: ON / OFF** | Toggle synced lyrics overlay (locked ON while player is minimized) |
  | **Party Soundboard** (`Applause`, `Airhorn`, `Cheer`, `Drumroll`) | Play low-latency SFX over TV audio |
  | **A/V Sync Offset** stepper (`-25 ms` / `+25 ms`) | Adjust video timing (`-250 ms` to `+250 ms`); `OK` resets to `0 ms` |
  | **Corner QR Badge: ON / OFF** | Toggle top-right corner QR badge during hidden-HUD playback |
  | **Host PIN Lock** (`Set 4-Digit PIN & Lock`, `Lock Stage`, `Unlock (Enter PIN)`, `Clear PIN`) | Open 3×4 numeric PIN pad to lock/unlock guest phone Skip & Queue Delete |
  | **Stream Diagnostics** | Expand/collapse live stream telemetry (mode, resolution/fps, video/audio codecs, bitrate, preload status) |

#### TV Search Modal
| Button / Control | Action |
| --- | --- |
| **Maximize** *(when minimized)* | Return to full-screen video player |
| **Search Text Field** | Press `OK` to enter edit mode (supports Google TV voice-to-text mic); press Search/Enter to submit |
| **Search** | Run YouTube search for the current query |
| **Karaoke: ON / OFF** | Toggle auto-appending `"karaoke"` vs `"official audio"` and re-run search |
| **Close** | Close Search modal |
| **Suggested Search Chips** | One-click search for popular karaoke songs |
| **Result Card** | Open **Track Action Dialog** (`Play Now`, `Add to Queue`, `Play Next`, `Cancel`) |

#### Settings Modal (4 Categories)
- **Appearance**: Theme selector (`Midnight Lounge`, `Golden Stage`, `Neon Club`, `Daylight Studio`), **UI Scale** (`85%`–`120%`), **Lyrics Text Size** (`85%`–`130%`), **Lyrics Highlight** (`Karaoke Sweep`, `Word Highlight`, `Line Only`), **HUD Auto-Hide Timeout** (`3s`, `5s`, `8s`, `12s`, `Never`).
- **Phone Remote**: **Phone Remote Web Server** (`ON`/`OFF` for Solo TV mode), **Refresh IP**, **Server Port** (`8080`, `8081`, `8888`, `9000`), **Corner QR Badge** (`ON`/`OFF`).
- **Playback**: **Default Karaoke Search Filter** (`ON`/`OFF`), **Smart Outro Auto-Skip** (`ON`/`OFF`), **Preload Next Track** (`ON`/`OFF`), **Saved A/V Sync Offset** (`-250 ms` to `+250 ms`), **Keep TV Screen Awake** (`ON`/`OFF`).
- **Data & About**: **Clear Up Next Queue**, **Clear Singer History & Key Memory**, **Reset All Settings to Defaults** (each prompts for confirmation), plus version and hardware cap summary.

---

### 3. Mobile Guest Web Remote (`assets/web/remote.html`)

#### Persistent Header & Navigation
| Control | Action |
| --- | --- |
| **Singer Input** | Set your singer name (saved in `localStorage`, autocompletes from TV database) attached to every song you queue |
| **Mini Now-Playing Bar** *(on Search & Queue tabs)* | Tap title to jump to the **Stage** tab; tap Play/Pause button to toggle playback |
| **Bottom Tabs** (`Search`, `Stage`, `Queue`) | Switch between song search, live stage controls, and Up Next queue (shows live queue badge count) |

#### Search Tab
| Button / Control | Action |
| --- | --- |
| **Search Input & `Search` button** | Search YouTube via the TV's NewPipeExtractor (`/api/search`) |
| **`×` (Clear search)** | Clear the search input |
| **Karaoke mode** checkbox | Toggle karaoke-filtered search results |
| **Quick Suggestion Chips** | Populate and run a popular karaoke search immediately |
| **`+ Queue`** (per result) | Add the song to the TV queue under the current Singer name |

#### Stage Tab
| Button / Control | Action |
| --- | --- |
| **Restart** | Restart the current track from `00:00` |
| **-10s** / **+10s** | Seek backward or forward 10 seconds |
| **Play / Pause** | Toggle playback |
| **Next** | Skip to the next queued song *(disabled when TV Host Lock is ON)* |
| **Key (Pitch)** slider & `-1 st` / `0 st` / `+1 st` | Transpose pitch from `-6` to `+6` semitones |
| **Tempo (Speed)** slider & `-0.05x` / `1.00x` / `+0.05x` | Adjust playback tempo from `0.75x` to `1.25x` |
| **Lead Vocals** slider (`0%`–`100%`) & `-10%` / `0% Cut` / `+10%` | Adjust center-channel vocal volume (`100%` turns Vocal Cut OFF) |
| **Vocal Cut: ON / OFF** | Toggle center-channel vocal removal |
| **Lyrics: ON / OFF** | Toggle the TV's synced karaoke lyrics overlay |
| **Party Soundboard** (`Applause`, `Airhorn`, `Cheer`, `Drumroll`) | Trigger sound effects on the TV |

#### Queue Tab
| Button / Control | Action |
| --- | --- |
| **Drag Handle (`=`)** | Touch-drag to reorder songs in the Up Next queue |
| **`▲` / `▼` Arrows** | Move a queued song up or down one position |
| **`×` (Remove)** | Remove a song from the queue *(disabled when TV Host Lock is ON)* |

---

## Development & Build

### Prerequisites
- Flutter SDK (Dart `^3.10.7`)
- **JDK 21** (Gradle 8.14 rejects JDK 25/26)
- Android SDK (API 28+ target device / Android TV or Google TV)

### Common Commands
```bash
# Static analysis
flutter analyze

# Run unit & widget tests
flutter test

# Verify Android Kotlin & Gradle debug build
cd android && ./gradlew assembleDebug

# Build split-per-ABI release APKs for Google TV dongles
flutter build apk --release --split-per-abi
```
