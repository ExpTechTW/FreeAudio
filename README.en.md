<div align="center">

<img src=".github/assets/icon.png" width="128" alt="FreeAudio">

# FreeAudio

**Audio control in the macOS menu bar: every app gets its own volume, output device and equalizer, with no audio driver to install.**

[![Release](https://img.shields.io/github/v/release/ExpTechTW/FreeAudio?label=Release&color=1B8A50)](https://github.com/ExpTechTW/FreeAudio/releases/latest)
[![Pre-release](https://img.shields.io/github/v/tag/ExpTechTW/FreeAudio?sort=date&label=Pre-release&color=orange)](https://github.com/ExpTechTW/FreeAudio/releases)
[![Build](https://img.shields.io/github/actions/workflow/status/ExpTechTW/FreeAudio/release.yml?branch=main&label=Build)](https://github.com/ExpTechTW/FreeAudio/actions/workflows/release.yml)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-000000?logo=apple&logoColor=white)](#download)
[![Discord](https://img.shields.io/discord/926545182407688273?logo=discord&logoColor=white&label=Discord&color=5865F2)](https://discord.gg/5dbHqV8ees)

[繁體中文](README.md) • **English** • [日本語](README.ja.md)

[Download](https://github.com/ExpTechTW/FreeAudio/releases/latest) • [Changelog](https://github.com/ExpTechTW/FreeAudio/releases) • [Report a problem](https://github.com/ExpTechTW/FreeAudio/issues)

</div>

## What is FreeAudio

FreeAudio is a macOS audio tool that lives in the menu bar. It gives every app its own volume, output device and equalizer, plays your sound on several devices at once, shows a live spectrum and measures loudness, and keeps speakers and microphones from opening by surprise.

It works through the Core Audio process taps built into macOS, so there's no virtual audio driver to install. Only the apps and devices you adjust go through FreeAudio; everything else plays straight to the hardware as usual. Everything happens live on this Mac: sound is never recorded, saved or sent anywhere.

## Screenshots

The screenshots show the Traditional Chinese interface.

<table>
<tr>
<td align="center"><img src="imgs/menu-bar.png" width="240" alt="Menu bar panel"><br>Menu bar panel: outputs, inputs and each app’s volume</td>
<td align="center"><img src="imgs/visualizer.png" width="520" alt="Visualizer"><br>Visualizer: the Ridges style, with the meters</td>
</tr>
<tr>
<td align="center"><img src="imgs/parametric-equalizer.png" width="240" alt="Parametric equalizer"><br>Parametric equalizer: drag the curve over the live spectrum</td>
<td align="center"><img src="imgs/settings-statistics.png" width="520" alt="Statistics"><br>Statistics: how long each device and app was used</td>
</tr>
</table>

<table>
<tr>
<td align="center"><img src="imgs/visualizer-analyzer.png" width="390" alt="Spectrum analyzer"><br>Spectrum analyzer: 20 Hz to 20 kHz with peak hold</td>
<td align="center"><img src="imgs/visualizer-aurora.png" width="390" alt="Aurora"><br>Aurora: a scene that moves with the music</td>
</tr>
<tr>
<td align="center"><img src="imgs/settings-hearing.png" width="390" alt="Hearing"><br>Hearing: how loud it is at your ears, and today’s dose</td>
<td align="center"><img src="imgs/settings-apps.png" width="390" alt="Apps"><br>Apps: each app’s sound settings</td>
</tr>
<tr>
<td align="center"><img src="imgs/settings-general.png" width="390" alt="General"><br>General: startup, language and permission</td>
<td align="center"><img src="imgs/settings-devices.png" width="390" alt="Devices"><br>Devices: switching devices, and new ones</td>
</tr>
</table>

## What it does

### Volume and output

- **Per-app volume**: every app has its own volume (0 to 200%), mute and left/right balance, and can play on a device of its own or on several at once. Apps you don't want to see can be hidden from the menu and adjusted in Settings.
- **Switching devices**: choose speakers and microphones in the menu, and set their volume and mute. That includes devices without a volume control of their own, such as HDMI displays.
- **Global Multi-Output**: play all your sound on several devices at once. Press ＋ next to a device under Output to add it, and ✓ to take it off. Each one has its own volume and sound settings, and individual apps can be left out.

### Sound

Press › next to an app or an output device in the menu.

| Feature | What it does | For |
|---|---|---|
| **Equalizer** | 10 bands (32 Hz to 16 kHz), ±12 dB and 22 presets, to the Music app's specification | Apps, devices |
| **Night Mode** | Narrows the gap between loud and quiet: explosions and scores come down, dialogue comes up. Made for films at night; music loses some of its dynamics | Apps, devices |
| **Channels** | Mono, or left and right swapped | Apps, devices |
| **Delay** | Plays a device a little later, to line it up with slower ones such as Bluetooth speakers | Devices |
| **Parametric Equalizer** | Drag a curve of your own over the live spectrum, with a preamp worked out so it doesn't clip. Or import the `ParametricEQ.txt` that [AutoEq](https://github.com/jaakkopasanen/AutoEq) publishes for your headphone model, to correct its sound | Devices |
| **Headphone Crossfeed** | Each ear hears a little of the other channel, as from speakers | Headphones |
| **Low-Volume Loudness** | Restores the bass the ear loses at low volume and leaves the dynamics alone. Everything gets slightly quieter, so nothing distorts | Devices |
| **Output Format** | Sets the device's sample rate and bit depth; when they match the music file, macOS doesn't have to resample | Devices |

### Visualizer and meters

- **Live spectrum**: the top of the menu shows what's playing; click it to open the visualizer. Turn it off in Settings › General if you don't need it.
- **Visualizer**: bars, ring, ridges, aurora, oscilloscope, spectrogram and spectrum analyzer in four color schemes, full screen or kept on top. Open it with Visualizer and Meters (⌘T) in the menu.
- **Meters**: integrated, momentary and short-term loudness (LUFS), loudness range, true peak, peak-to-loudness ratio, channel levels, stereo image and phase correlation, along with the device's current output format.

Keys in the visualizer:

| Key | Action | Key | Action |
|---|---|---|---|
| `1`–`7`, `←` `→` | Change the picture | `C` | Change the colors |
| `M` | Show or hide the meters | `R` | Measure again |
| `F` | Full screen | `T` | Keep on top |

### No surprises

- **Keep Chosen Devices**: only the speaker and microphone you chose in FreeAudio are used. When macOS switches to another device by itself, such as headphones you just connected, or you switch in Control Center, that device is locked and muted until you press Unlock and Use. If your chosen device disappears, you’re told, and nothing else takes over.
- **Quiet new devices**: a speaker or microphone connected for the first time starts at 0% and muted.
- **Microphones stay muted**: a microphone muted in FreeAudio only opens again in FreeAudio. If macOS or another app unmutes it, FreeAudio mutes it again at once. While it's muted, the menu bar icon is a red slashed microphone.
- **Microphone shortcuts**: your own keys to toggle, mute or unmute the microphone from any app, with the result shown in the top-right corner of the screen.

### Records

- **Statistics**: how long each device and app was in use, how loud, and when it was muted, by the hour and on a timeline of the day.
- **Hearing**: estimates how loud the sound at your ears is, with today's dose, each day's level curve and the weekly allowance. It alerts you when it's too loud for too long, and sums up each week.

Records stay on this Mac for 365 days; export them as CSV or clear them whenever you like.

### And also

- **Remembers your sound**: devices, volume and mute come back after a restart.
- **Automatic updates**: from GitHub, and only builds signed by the same developer are installed.
- **Three languages**: 繁體中文, English and 日本語, following the system by default.

## Download

FreeAudio needs **macOS 26 or later**, on Apple silicon or Intel.

1. Download `FreeAudio-<version>.zip` from [Releases](https://github.com/ExpTechTW/FreeAudio/releases/latest), unzip it, move FreeAudio.app to your Applications folder and open it. It's notarized by Apple, so it opens straight away.
2. The first time you adjust an app, macOS asks for System Audio Recording access: choose Allow. You can also press Allow Access… in the menu bar panel or in Settings.
   - If no dialog appears, open System Settings › Privacy & Security › Screen & System Audio Recording, and add FreeAudio with + under System Audio Recording Only.
   - If you chose Don't Allow before, turn FreeAudio on in that same list.
3. To have your sound settings restored after a restart, turn on Open at Login in Settings.

FreeAudio checks for updates when it starts and every 6 hours after, and tells you when a new version is out; Check Now in Settings › Updates checks right away. If the menu bar icon is hidden, open FreeAudio again (from Finder or Spotlight) to show its Settings window.

### Releases and pre-releases

| | Name | Published |
|---|---|---|
| Release | `27.1`: year and number | By hand |
| Pre-release | `26w52a`: year, week, and which of that week's builds | Automatically, with every push to `main`; unreviewed, so it may have problems |

To try new builds early, turn on Get Pre-releases in Settings › Updates. A release only updates to releases, and a pre-release only to pre-releases. The bottom of the menu bar panel shows the version in use, and whether it’s a release or a pre-release.

## Known limitations

- FreeAudio can't run alongside other tap-based audio tools (BetterAudio, SoundSource, FineTune and the like), or sound is processed twice; the panel points it out when it sees one.
- A browser plays all of its tabs from one audio process, so the whole browser is adjusted together.
- Sound that goes through FreeAudio is delayed very slightly.
- Siri's voice processing may ignore a muted microphone. To be sure Siri can't hear you, turn off Siri's listening in System Settings.
- The live spectrum and the meters follow the system's current output device; apps sent to another device don't show up in them.
- The output format is yours to choose and doesn't follow each song: macOS doesn't tell apps the sample rate of a file another app is playing.
- Hearing levels are estimates based on typical hardware, not measurements. If your headphones or speakers play louder or quieter, calibrate them in Settings › Hearing.

## Reporting a problem

Describe what happened, and which version you use, in [Issues](https://github.com/ExpTechTW/FreeAudio/issues). FreeAudio keeps a log of the last 3 days with every device switch, volume and mute change: press Open Folder next to Logs in Settings › General, and attach the file from that time to make the cause easier to find. The log (in Traditional Chinese) names your devices and apps, so you may want to read it first.

## Development

You need macOS 26 or later, Xcode 26 or later, and [mise](https://mise.jdx.dev). `mise.toml` pins the version of Swift, the same one CI uses.

```bash
git clone https://github.com/ExpTechTW/FreeAudio.git
cd FreeAudio
git config core.hooksPath .githooks   # check commit messages as you commit
mise install                          # install the pinned Swift
mise exec -- swift test               # run the tests
mise exec -- scripts/build-app.sh     # build build/FreeAudio.app
open build/FreeAudio.app
```

- Builds are signed with the Developer ID or Apple Development certificate in your keychain. Without one they're signed ad hoc, so macOS asks for permission again after every build and the app can't update itself.
- Commit messages are the changelog. Their format is in [commit.md](commit.md) (in Traditional Chinese), and a git hook and CI check it.

### How it works

FreeAudio only processes the apps and devices whose settings you changed. Each "route" is a process tap plus a private aggregate device: the tap captures the app's sound and silences its own output, and FreeAudio applies volume, balance, equalizer and a limiter in the IO callback before playing it on the target device.

- An app that follows the system output is captured only on its way to that device; an app sent to a device of its own is captured in full.
- The output devices' equalizers and Global Multi-Output use taps that leave out FreeAudio itself and other audio tools, so there's no feedback.
- Routes only start when there's sound, and go back to waiting 15 seconds after an app stops playing, so output devices can sleep.
- When an output device is itself an aggregate (such as a Multi-Output Device), its member devices make up the route.
- While hearing is monitored, or the menu with its live spectrum or the visualizer is open, one more tap, which neither mutes nor plays anything, listens to the default output. The spectrum, loudness and visualizer are all worked out from it. A covered window stops drawing and only keeps measuring; a closed one stops altogether.
- Hearing uses the same tap to measure what the default output plays (its A-weighted level each second). Adding the device's volume and a reference level for its kind of device estimates the level at your ears.

| File | What's in it |
|---|---|
| `App/` | The app’s entry point, settings and saving them, languages, shortcuts, logs, the permission, and automatic updates (comparing versions, downloading, verifying and replacing) |
| `Audio/` | Core Audio: devices and processes, working out the routes from the settings (`RoutePlan`), starting and stopping them (`RouteEngine`), taps and aggregate devices (`AudioRoute`), real-time processing (`DSP`), the parametric equalizer, crossfeed and low-volume loudness, output formats, and the rules for keeping chosen devices and muted microphones |
| `Controller/` | `AudioController`: watches devices and processes, and applies the settings. A file per topic: levels, locking, microphone, remembered settings, apps, outputs, records |
| `Live/` | Live sound: spectrum, loudness and true peak, levels and waveform, and the canvas that draws them in the menu |
| `Visualizer/` | The visualizer window: Metal shaders and drawing, the seven styles, and the meters |
| `Records/` | Recording and working out statistics and hearing exposure, kept minute by minute in SQLite |
| `Interface/` | The menu bar panel, the Settings window and its pages, alerts and shared controls |
| `Resources/` | The strings in three languages |
| `Packaging/AppIcon.icon` | The icon’s SVG layers; after editing them in Icon Composer, run `scripts/make-icon.sh` |

### Where the equalizer comes from

- Bands and range: the Music app's AppleScript dictionary (`Music.app/Contents/Resources/com.apple.Music.sdef`) lists 10 bands from 32 Hz to 16 kHz, each band and the preamp ranging from −12 to +12 dB.
- Presets: all 22 are copied as they are from `~/Library/Preferences/com.apple.Music.eq.plist` (`eqps:129:EQPresets`, in 0.01 dB). Their names are the Music app's localized ones, including the five it renamed, such as Increase Bass.
- Filters: the Music app doesn't publish its filter shapes; FreeAudio uses an octave-wide peaking filter (Audio EQ Cookbook) for each band.

### What the meters and Hi-Fi features are based on

- Loudness and true peak: the K-weighting and gating of [ITU-R BS.1770](https://www.itu.int/rec/R-REC-BS.1770), with momentary, short-term and loudness range following [EBU Tech 3341](https://tech.ebu.ch/docs/tech/tech3341.pdf) and [Tech 3342](https://tech.ebu.ch/docs/tech/tech3342.pdf).
- Headphone Crossfeed: the filters and three settings (Natural, Chu Moy, Jan Meier) of [bs2b](https://bs2b.sourceforge.net/).
- Low-Volume Loudness: one low-shelf filter approximating the difference between equal-loudness contours, after [a loudness compensation paper from SMC 2019](https://zenodo.org/record/3249289).

## License

[FreeAudio Public License](LICENSE). **This is a source-available license, not an open-source one**: the source code is public to read and to contribute to, but commercial use is prohibited, and so is using it to build a product that competes with FreeAudio. The full terms are in [LICENSE](LICENSE).
