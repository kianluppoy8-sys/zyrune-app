# ZYRUNE for iPhone

A Swift version of the Android app, for iOS 16.1 and up.

## Get the .ipa

1. On GitHub, open **Actions › iPhone app › Run workflow**.
2. When it's done, open the run and download **ZYRUNE-ipa**. Unzip it to get `ZYRUNE.ipa`.
3. Install it with [Sideloadly](https://sideloadly.io) or [AltStore](https://altstore.io). With a free Apple ID it
   has to be refreshed every 7 days.

On a Mac you can build it yourself: `brew install xcodegen`, run `xcodegen` here, then open `ZYRUNE.xcodeproj`.

## Where things are

| File | What it does |
|---|---|
| `Sources/Catalog.swift` | Songs, albums, artists and charts, from Deezer |
| `Sources/YouTube.swift` | Finds a song on YouTube Music and gets its audio. Mirrors Android's `YouTube.kt` |
| `Sources/Player.swift` | The queue, background playing and the lock screen |
| `Sources/Mixer.swift` | Vocals against music. Mirrors Android's `Mixer.kt` |
| `Sources/SoundCore.swift`, `SoundTap.swift` | The sound presets. Mirrors Android's `Sound.kt` |
| `Sources/Library.swift` | Favorites, playlists, downloads and history, in one file on the phone |
| `Sources/Suggest.swift` | Suggestions from what you play and where you are |
| `Sources/Spotify.swift`, `SongList.swift` | The import: Spotify links, pasted song lists and files. Mirrors Android's `SongList.kt` |
| `Sources/OrbitView.swift` | Home |
| `Sources/Themes.swift` | The themes, their backgrounds, and the editor for your own |
| `Sources/Pages.swift`, `More.swift`, `SettingsView.swift`, `PlayerView.swift`, `Look.swift` | The other screens and the shared look |

## Not here yet

Android's yt-dlp fallback for songs YouTube refuses.
