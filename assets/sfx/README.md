# StageCast TV — Party Soundboard SFX Assets

Place your royalty-free Ogg Vorbis sound effects in this directory using the
exact filenames below so the guest phone remote (`PLAY_SFX`) and TV `Audio & Sync`
drawer can trigger them via Android `SoundPool`:

| Filename | WebSocket `sfxId` | Recommended Duration |
| :--- | :--- | :--- |
| `applause.ogg` | `applause` | 2–5 s |
| `airhorn.ogg` | `airhorn` | 1–2 s |
| `cheer.ogg` | `cheer` | 2–4 s |
| `drumroll.ogg` | `drumroll` | 2–4 s |

## Recommended Encoding
- **Container / Codec:** Ogg Vorbis (`.ogg`)
- **Sample Rate:** 44.1 kHz or 48 kHz stereo (or mono for smaller size)
- **File Size:** Keep each clip under **1 MB** so `SoundPool` decodes quickly in
  RAM on 2 GB Google TV dongles and split APKs stay `<= 25 MB`.

## Optional / Graceful Fallback
This `README.md` keeps the `assets/sfx/` folder registered in `pubspec.yaml` so
Flutter builds never fail when `.ogg` clips are missing. At runtime,
`SoundboardPlayer.kt` skips any absent `.ogg` file cleanly with an informational
log entry and returns `false` without throwing or crashing.
