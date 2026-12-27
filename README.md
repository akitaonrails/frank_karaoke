<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/karaoke-full-dark.png">
    <img src="docs/karaoke-full-light.png" alt="Frank Karaoke" width="400" style="background:white;border-radius:16px;padding:20px;">
  </picture>
</p>

<p align="center">
  <strong>Sing any YouTube song. Get scored in real-time.</strong>
</p>

---

Frank Karaoke wraps YouTube with a real-time singing scoring overlay. Search for any song on YouTube, sing along, and see your score update live. No pre-made song files needed — the app analyzes the video's audio and your voice simultaneously using pitch detection and signal processing.

Built with Flutter for Android and macOS.

## Shared queue on macOS

1. Open Frank Karaoke on the Mac and keep it running. Allow incoming connections if macOS asks.
2. Connect the phones to the same Wi-Fi and scan the QR code in the upper-right corner. Click the code on the Mac to enlarge it and see the queue.
3. Enter a song or artist on the phone and tap **+** on a result. The Mac adds “karaoke” to guest searches unless the term is already present. Direct searches on the Mac work as usual.
4. Open **Queue** to see upcoming videos. Anyone in the room can drag a song by its handle, move it one position with the arrows, remove a request or confirm a skip. Changes appear on all devices.
5. The first request starts when the player is idle. The Mac plays the updated queue in order, with a five-second score screen between songs. Choosing a video on the Mac replaces the current song and keeps pending requests.

The room is anonymous and runs over local HTTP and WebSocket on a trusted network. No installation or account is required on the phones. Only the Mac plays audio and scores singing. Closing the app clears the queue. Scan again if the Mac changes networks. Guest Wi-Fi with client isolation can block access between devices.

YouTube search and playback require internet access. If autoplay is blocked, click the play prompt on the Mac. A queued video that fails to start within 45 seconds is skipped. Ads extend that wait.

## Screenshots

<p align="center">
  <img src="docs/screenshots/scoring-in-action.jpg" alt="Scoring in action" width="600">
</p>

*Real-time scoring overlay on top of a YouTube karaoke video. The pitch trail (bottom left) shows your singing in green dots, the score (bottom right) updates live, and the current note is displayed at top right.*

<p align="center">
  <img src="docs/screenshots/score-display-detail.jpg" alt="Score display detail" width="600">
</p>

*Detailed view of the scoring interface: live score with feedback text, overall score for the entire song, pitch trail canvas with note grid markers (C3-G5), and the gear icon for settings.*

<p align="center">
  <img src="docs/screenshots/scoring-modes-selector.jpg" alt="Scoring modes" width="400">
</p>

*Tap the score box to choose between 4 scoring modes. Each mode evaluates your singing differently — from precise pitch matching to combo-based streak scoring.*

<p align="center">
  <img src="docs/screenshots/settings-panel.jpg" alt="Settings panel" width="400">
</p>

*Settings panel: choose a mic preset for your environment (clean external mic, room mic, or noisy party), adjust pitch shift for songs outside your vocal range, restart the song, or calibrate the mic for your room's noise level.*

## Pitch Shift

Songs too high or too low for your voice? Use the pitch shift controls in the settings panel to transpose the music up or down by up to 6 semitones. The YouTube video's audio pitch changes in real-time, and the scoring automatically adjusts to match — so you sing in your comfortable range and still get scored correctly.

Under the hood, this uses the HTML5 video element's `playbackRate` with `preservesPitch=false`. Small pitch changes (±2-3 semitones) have a barely noticeable speed difference (~6% per semitone).

## How It Works

1. **Open the app** — YouTube loads inside the app with the Frank Karaoke logo
2. **Search for a karaoke video** — any YouTube video works, but instrumental karaoke tracks give the best results
3. **Start singing** — the microphone starts while reference audio is analyzed in the background
4. **Sing along** — the video plays and your score updates in real-time based on your microphone input
5. **See your results** — the live score reflects your current performance, while the overall score tracks the entire song
6. **Play the same song again** — the pitch oracle data is cached locally, so repeat plays start instantly with no download

The app injects an HTML/CSS overlay directly into the YouTube page via JavaScript — the scoring display, pitch trail, settings panel, and mode selector are all rendered inside the webview.

## Scoring: An Honest Explanation

### Why scoring is approximate

Traditional karaoke machines (SingStar, Joysound, DAM) ship with **pre-made melody reference files** for every song — they know exactly which note you should be singing at every moment. Frank Karaoke doesn't have that. Instead, it works with any YouTube video by analyzing the audio in real-time.

This means:

- **Without the pitch oracle** (when compatible reference audio is unavailable), the app scores pitch stability, melodic movement, and interval quality from the microphone.
- **With the pitch oracle** (when the reference audio downloads successfully), the app knows what the music sounds like at every moment. It compares your voice's pitch against the reference to distinguish your singing from speaker bleed — if the mic detects the same pitch as the music, it's the speaker, not you. The first play of a song takes a few seconds to analyze; after that, the data is cached locally and loads instantly on repeat plays.
- **The phone mic challenge**: On Android with the built-in mic, the microphone captures your voice *plus* the music playing from the speaker. The app uses three layers of filtering: (1) adaptive RMS baseline calibrated from the instrumental intro to distinguish voice from speaker volume, (2) a 200-3500 Hz bandpass filter to reduce instrumental bleed, and (3) pitch oracle comparison to identify speaker bleed by matching detected pitch against the reference audio.

For detailed technical background, see [docs/scoring.md](docs/scoring.md).

### The 4 Scoring Modes

Each mode evaluates a different aspect of singing quality. Tap the score box during playback to switch modes.

#### 🎯 Pitch Match

**Best for:** Songs you know well

Scores how cleanly you hit musical notes. The app detects your pitch and checks if it lands precisely on a note (C, D, E...) rather than drifting between notes. Holding steady notes scores higher than wobbling. Uses the YIN algorithm for pitch detection with a bandpass filter to isolate vocal frequencies.

#### 〰️ Contour

**Best for:** Learning new songs

Scores the *shape* of your melody — are you going up when the melody goes up, and down when it goes down? This mode doesn't care which exact note you hit, only the direction and flow of your singing. Measures pitch range and significant melodic movement over a rolling window.

#### 📐 Intervals

**Best for:** Singing in a different key

Scores the *jumps* between consecutive notes. A step of 2 semitones (whole step) scores highest. Small musical intervals like thirds and fourths score well. Wild jumps of an octave or more score low. Rewards proper musical phrasing regardless of which key you're singing in. Uses a Gaussian scoring curve centered at the whole step.

#### 🔥 Streak

**Best for:** Parties and competition

Pitch scoring with a combo multiplier. Every consecutive good frame builds your streak counter (5x, 15x, 30x ON FIRE!). The longer the streak, the more bonus points. One bad note resets the counter to zero. Silence during instrumental breaks freezes the streak safely. The most dynamic and exciting mode.

### Why these scoring systems?

The choice is based on research from academic papers on singing assessment (Nakano et al. 2006, Tsai & Lee 2012) and analysis of how professional karaoke systems work. Without per-song reference data, these four approaches cover the main dimensions of vocal quality that can be measured from audio alone:

- **Intonation** (Pitch Match) — are you in tune?
- **Melodic shape** (Contour) — are you following the melody?
- **Phrasing** (Intervals) — are your note transitions musical?
- **Consistency** (Streak) — can you sustain quality over time?

Each produces genuinely different scores for the same performance, giving users variety and the ability to choose what matters most to them.

## Technical Stack

- **Flutter** — Android and macOS
- **Riverpod** — state management
- **webview_flutter** — YouTube embedding
- **youtube_explode_dart** — audio stream extraction for the pitch oracle
- **record** — microphone PCM capture
- **audio_decoder** — reference audio decoding with MediaCodec on Android and AVFoundation on macOS
- **YIN algorithm** — pitch detection (pure Dart implementation)
- **Bandpass filter** — 200-3500 Hz IIR filter for vocal isolation

## Building Locally

### Prerequisites

- Use [Flutter](https://docs.flutter.dev/get-started/install) 3.50.3 for both platforms. FVM reads the version from `.fvmrc`.
- For **Android**, use JDK 25 and the Android SDK. Use a device or emulator (API 24+). A physical device is recommended for mic testing.
- For **macOS**, install Xcode and its command-line tools. The app requires macOS 12 or later.

### Android

```bash
# Clone the repository
git clone <repo-url>
cd frank_karaoke

# Get dependencies
flutter pub get

# Run on a connected Android device
flutter run -d <device_id>

# Or build a debug APK for sideloading
flutter build apk --debug

# The APK will be at:
# build/app/outputs/flutter-apk/app-debug.apk
```

### Sideload the APK

1. Transfer `app-debug.apk` to your Android device
2. On the device, open the file and tap **Install**
3. You may need to enable "Install from unknown sources" in Settings > Security
4. Grant microphone permission when prompted on first use

### macOS

Run these commands from the repository root.

```bash
flutter pub get
flutter run -d macos

# Build a local release app
flutter build macos --release
open 'build/macos/Build/Products/Release/Frank Karaoke.app'
```

Allow microphone access when prompted. To grant access later, open **System Settings → Privacy & Security → Microphone** and enable **Frank Karaoke**.

### First use

1. The welcome screen explains the app and scoring modes
2. Tap the gear icon to open settings — **calibrate your mic** before singing (it takes 3 seconds and adapts to your room's noise level)
3. Search for a karaoke video and play it
4. Tap the score box to choose your preferred scoring mode
5. Sing!

## Project Structure

```
lib/
  core/           # constants, audio presets, scoring modes, logo assets
  features/
    audio/        # mic capture, pitch detection, bandpass filter, voice isolation, pitch oracle
    scoring/      # scoring engine, scoring session (multi-mode)
    overlay/      # HTML/CSS/JS overlay injected into YouTube webview
    youtube/      # webview, audio extraction, URL parser
  state/          # Riverpod providers
  ui/             # screens, theme
docs/
  IDEA.md         # original product vision
  scoring.md      # comprehensive scoring research and architecture
  screenshots/    # app screenshots
```

## Research

The scoring system is based on published research in singing assessment. See [docs/scoring.md](docs/scoring.md) for the full analysis covering:

- How SingStar, Joysound, and DAM karaoke machines score singing
- Academic papers on reference-free vocal quality assessment
- The pitch oracle architecture for speaker bleed detection
- Voice isolation challenges on Android's built-in mic
- Latency and sync considerations for Bluetooth speakers
- The implementation roadmap from current state to UltraSinger integration

## License

This project is for personal and educational use.
