# StageCast TV — Party Soundboard SFX Assets

Default 32 kHz, 16-bit mono PCM `.wav` sound effects are bundled out of the box
so the guest phone remote (`PLAY_SFX`) and TV `Audio & Sync` drawer work
immediately via Android `SoundPool`:

| Default File | Custom Override | WebSocket `sfxId` | Duration |
| :--- | :--- | :--- | :--- |
| `applause.wav` | `applause.ogg` | `applause` | 3.0 s |
| `airhorn.wav` | `airhorn.ogg` | `airhorn` | 1.85 s |
| `cheer.wav` | `cheer.ogg` | `cheer` | 2.8 s |
| `drumroll.wav` | `drumroll.ogg` | `drumroll` | 2.7 s |

## Lookup Order & Custom Overrides
At runtime, `SoundboardPlayer.kt` searches `assets/sfx/` in priority order:
**`.ogg` → `.wav` → `.mp3`**.

To replace any built-in sound with your own royalty-free clip, drop an `.ogg`
file with the matching filename (e.g., `airhorn.ogg`) into this folder and
rebuild. Keep each clip under **1 MB** so `SoundPool` decodes quickly in RAM on
2 GB Google TV dongles and split APKs stay `<= 25 MB`.

## Built-In Fallback
If a clip is missing or fails to decode on a device, `SoundboardPlayer.kt`
automatically synthesizes a compact 22.05 kHz 16-bit mono WAV fallback into
`cacheDir/sfx/` and plays it cleanly without throwing or crashing.
