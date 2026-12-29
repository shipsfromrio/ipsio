# Ipsio

Records classes and meetings on a Mac **with sound**: the screen, the
computer's audio and, in meeting mode, your voice on a separate track. Start
and stop it from the menu next to the clock, or let it run **by itself from
your calendar**: every meeting with a Meet, Zoom, Teams or Webex link is
recorded from start to end, with its name in the file.

The name comes from *ipsis verbis*: exactly as it was said.

*Em português: [LEIAME.md](LEIAME.md).*

## What it solves

macOS does not record its own sound. Shift+Cmd+5 and QuickTime record a silent
screen, and you find out at the end of the day. Ipsio puts together what it
takes for that not to happen, and checks while it records:

| What goes wrong | How it shows | What Ipsio does |
|---|---|---|
| Recording with Shift+Cmd+5 / QuickTime | 8 h of video, 228 GB, zero audio | records through the BlackHole driver |
| Changing only the system output | Zoom sends sound to the speaker IT picked (so does Meet); a whole morning at -91 dB | the speaker inside Zoom/Teams/Meet is the `Ipsio` device; the meter flags it within 90 s |
| Checking "there is an audio track" | the track existed, and was silent | measures VOLUME, one sample per second, in the same ffmpeg that records |
| Finding the silence at the end | hours of nothing | yellow icon and an alert after 90 s of silence |
| Microphone without permission | macOS raises no error: it delivers digital silence | microphone below -80 dB = dead (a voice is near -32 dB, an empty room near -60); alert within 90 s |
| Your voice hiding a silent computer track | the mix sounds fine, the others are missing | the meter, the check and the test read the computer track alone, never the mix |
| The Mac sleeps or the display turns off | black or cut recording | `caffeinate` tied to the recorder; Mac kept awake with a meeting coming |
| The recorder dies (disk, power) | the file stops growing, silently | the app sees the dead process and tells you with the log tail |
| Recording to `.mp4` | an abrupt cut corrupts it | `.mkv`, readable even when cut |
| Starting with no driver, device, disk or permission | found out at the end | a preflight that REFUSES, with the reason in words |
| A weekly meeting in the calendar | reading only the first slot records one week and misses the rest | reads the repeat rule, exceptions, moved and cancelled occurrences |

Size: ~1.8 GB per hour (hardware H.264, 12 fps, 4 Mbps).

## Install

Needs macOS 13 or newer, [Homebrew](https://brew.sh) and the Command Line
Tools (`xcode-select --install`). In the repository folder:

    bash install.sh

It installs `ffmpeg`, `switchaudio-osx` and the `blackhole-2ch` driver,
reloads the audio system, creates in code the **`Ipsio`** output device (plays
on your speaker and sends the same sound to BlackHole), creates a local
certificate that keeps the permissions across updates, and starts the menu-bar
app, which comes back by itself at every login. It asks for the Mac's password
three times (driver, audio reload, certificate). It refuses to run while a
recording is in progress.

Then, once, the **Set up Ipsio** window opens by itself. It lists what Ipsio
needs, one line each, green or red, and every red line has the one button
that fixes it:

| Line | The button |
|---|---|
| ffmpeg, SwitchAudioSource, BlackHole | **Install**: opens Terminal with the Homebrew command (BlackHole asks for the Mac's password) |
| Sound output `Ipsio` | **Create**: one click, no password |
| Screen Recording permission | **Open Settings**: turn on "Ipsio"; the app closes and reopens by itself |
| Microphone permission | **Allow**. Needed even for classes: BlackHole is an audio input to macOS |
| Microphone for meeting mode | **Open Sound**, to pick the real microphone |
| Recordings folder, disk space | **Choose folder** |
| Calendar (optional) | **Connect** |

The list checks itself again every few seconds, so a line turns green as soon
as it is fixed, wherever it was fixed. When every required line is green, it
offers **Test now (20 s)**: records, the Mac speaks a sentence, measures,
deletes and gives the verdict (in meeting mode it also checks the microphone).

One step only you can do: in Zoom, gear, Audio, Speaker = `Ipsio`; in Teams,
Settings, Devices; in Google Meet, once in the call, Settings, Audio, Speakers
= `Ipsio`. Meet does NOT follow the system output: measured in real use, it
picks its own sound output, and Ipsio switching the system output while
recording is not enough.

The window opens again at launch whenever something required goes missing,
and any time from the menu, **Check setup**. From Terminal: `ipsio doctor`
(exit 0 only when complete). `doctor` also WARNS, without refusing and without
changing the exit code, about two things that cost recordings: the macOS
automatic login turned off (after a restart for an update or a power cut the
Mac waits at the login window, and nothing records until someone logs in) and
another recorder alive (an ffmpeg capturing through avfoundation outside
Ipsio, or an older script such as `aula-grava.sh`): two programs reading
BlackHole at once can leave one of them silent. With the calendar connected,
the setup window shows the automatic login as a line of its own: red when off,
without holding the Test button, because with FileVault on it cannot be turned
on at all. Ipsio only tells; it never changes the login setting.

## Use

The circle next to the clock: white when stopped, red when recording, yellow
with an exclamation mark when the sound (or the microphone) is gone for 90 s.

- **Record now / Stop and save.** On stop, the verdict for the whole
  recording comes right away: `sound OK (average -20 dB, silence 3% of
  the time)`, `RECORDING SAVED, BUT SILENT` or `RECORDING SAVED, WITH SOUND
  GAPS`. A clean recording
  becomes a notification; a problem becomes a popup.
- **Mode.** *Class*: computer sound only. *Meeting*: computer sound + your
  microphone (the system default input, or `MICROPHONE` in the conf). A
  meeting file has three audio tracks: **1** mix, **2** computer only (the
  others), **3** microphone only (you). The separate tracks let a
  transcription know who spoke.
- **Upcoming recordings.** What the calendar will record. Clicking a meeting
  skips (or un-skips) just that one; skipping the one being recorded stops it
  right away. Stopping a calendar recording by hand also counts as skipping.
- **Title, Folder, Recent recordings, Language (pt/en).** Files go to
  `~/Movies/Ipsio/YYYY-MM-DD_HH-MM Title.mkv`.

From Terminal, the same recipe (the app only calls this script):

    ipsio start | stop | level | check | status | test
    ipsio-calendar            # what the calendar would record now
    ipsio cut <file> ['YYYY-MM-DD HH:MM HH:MM Name' ...]
    ipsio open-link <meeting link>   # with OPEN_LINK=1: old meeting tabs closed, the link in a new window

**One recording, several meetings.** A recording that ran across
back-to-back meetings (started by hand, or kept going) stays one file. `ipsio
cut` writes one file per meeting next to it, `YYYY-MM-DD_HH-MM Name.mkv`,
copied with `ffmpeg -c copy` (no re-encoding, every track), each with its own
`.sha256` and `.start`, read-only. The original is only read: it keeps its
name, its hash and its read-only flag. The meetings are lines in the
`calendar.txt` format, as arguments; with none it reads `~/.ipsio/calendar.txt`,
and `-` reads them (or `ipsio-calendar` lines) from stdin. The cut is placed
from the recording's `.start`, to the second (without one, from the name, to
the minute): back-to-back meetings are cut at the shared minute, an
overlapping one takes over at the first one's end, a gap stays with the first
meeting, and the first and last pieces keep the margins. A stream copy can
only start on a keyframe, so a piece may begin a second or two early: nothing
is lost at the cut. A line it does not understand refuses the whole cut.

## Calendar: recording by itself

Every 5 minutes the app reads the configured sources. Each meeting is recorded
from 2 minutes before the start to 5 minutes after the end, in meeting mode.
Back-to-back meetings become two files: the first one keeps recording until
its scheduled end, then the second takes over. An invite that overlaps the
meeting being recorded never cuts it; if it ends after it, it takes over at
that end. A recording started by hand is never stopped or replaced by the
calendar. If a reading fails (network, for example), the last good reading
still counts, and the menu says since when. After 2 hours without a full
reading, the menu line turns into a warning and a notification says why: a
meeting added since would be missed. With a meeting in the next 15
minutes the Mac does not idle-sleep.

A meeting that runs late is not cut at the invite's end. When a calendar
recording reaches its end plus `CALENDAR_AFTER_MIN` and the computer track
(not the microphone) had sound in the last 2 minutes, it keeps going in steps
of 5 minutes, up to `CALENDAR_EXTEND_MAX_MIN` (60). It stops at the first step
that ends with 2 minutes of silence, when the next meeting starts, or when
someone stops it. The menu says `extended: the meeting still has sound`.

Fifteen minutes before each calendar meeting (`CALENDAR_PREFLIGHT_MIN`), the
app runs the same checks as `ipsio doctor`, in the mode the calendar records
in, plus its own two permissions, free disk for the whole meeting (about 2 GB
per hour on top of `MIN_FREE_GB`) and a stale calendar. Anything red becomes
a notification, the `ON_ALARM` hook (`preflight`) and a yellow icon until the
meeting, while there is still time to fix it; a green result says nothing.
Without this, the refusal came only at the start, with the person already in
the call. It does not run while recording.

Optional, off by default: with `OPEN_LINK='1'` in the conf, a minute before
each calendar meeting (`OPEN_LINK_BEFORE_MIN`) the app opens its link in a
clean browser window (`ipsio open-link <link>`). A browser that restores its
last session used to re-enter old meeting rooms, and the room heard itself.
So first it closes every other meeting tab (Meet, Zoom, Teams, Webex) of
`OPEN_BROWSER`, back to front: the browser numbers tabs by position, and
closing tab 2 first would turn tab 3 into tab 2 and close the wrong one. A tab
already in the same meeting is kept and no second one opens (someone may
have joined early). Only meeting links open; each meeting opens once, and
not at all once as many minutes have passed since its start. The first time, macOS asks
to let Ipsio control the browser (Automation). A link the browser does not
open gives an alert and the `open_failed` alarm (below).

Sources (you can use more than one; no credential lives in the code):

| Source | How to turn it on | What is kept |
|---|---|---|
| **Mac Calendar** (every account already in the Calendar app) | menu, **Connect calendar…**, **Mac's Calendar**, then **Allow** (or `CALENDAR_MACOS=1` in the conf) | same filters as iCal; no address to paste, nothing leaves the Mac |
| **Secret iCal** (Google, Outlook, iCloud) | menu, **Connect calendar…**, paste the address (or write it in `~/.ipsio/calendar.url`, one per line) | events with a Meet, Zoom, Teams or Webex link; not all-day, cancelled, or declined by you (with `CALENDAR_ME`) |
| **List** | `~/.ipsio/calendar.txt`, lines `YYYY-MM-DD HH:MM HH:MM Name` | everything |
| **Command** | `CALENDAR_COMMAND='...'` in the conf; it prints lines in the list format | everything; the door for a calendar behind its own credential (OAuth, a company API): the credential stays in your program. Killed after 60 s |

In Google Calendar, the iCal address is in Settings, your calendar,
"Integrate calendar", **Secret address in iCal format**. It gives read access
to the whole calendar to anyone who has it, so **Connect calendar…** takes it
in a password field, reads it once, saves it only if it answered with a
calendar (a bad paste never replaces one that works), and writes
`calendar.url` readable only by you (`chmod 600`). Ipsio never prints it, not
even in error messages. To check before trusting it:

    ipsio-calendar

Known limit: Outlook feeds may use Windows time-zone names
(`E. South America Standard Time`). Ipsio does not read `VTIMEZONE` blocks
yet, so such an event falls back to the Mac's time zone, with a warning in the
menu. It is right as long as the Mac and the calendar share a time zone.

## Configuration

`~/.ipsio/conf`, shell format. The menu writes it; editing by hand works too.

| Key | Default | What it is |
|---|---|---|
| `MODE` | `class` | `class` or `meeting` |
| `MICROPHONE` | default input | exact microphone name in meeting mode |
| `TITLE` | empty | goes into the name of manual recordings |
| `RECORDINGS_DIR` | `~/Movies/Ipsio` | where the `.mkv` files go |
| `OUTPUT_DEVICE` | `Ipsio` | the multi-output device |
| `MIN_FREE_GB` | `20` | below this, it refuses to start |
| `UI_LANGUAGE` | system language | `pt` or `en` |
| `CALENDAR_AUTO` | `1` | `0` turns automatic recording off (the list stays in the menu) |
| `CALENDAR_BEFORE_MIN` / `CALENDAR_AFTER_MIN` | `2` / `5` | margins around each meeting |
| `CALENDAR_PREFLIGHT_MIN` | `15` | minutes before each meeting for the preflight; `0` turns it off |
| `CALENDAR_EXTEND_MAX_MIN` | `60` | how far past its window a calendar recording may run while the computer track still has sound; `0` turns it off |
| `CALENDAR_MODE` | `meeting` | mode of calendar recordings |
| `CALENDAR_ME` | empty | your calendar e-mail, to skip what you declined |
| `CALENDAR_LINK_ONLY` | `1` | `0` also records iCal events without a link |
| `CALENDAR_MACOS` | empty | `1` reads the Mac Calendar app (above) |
| `CALENDAR_COMMAND` | empty | command source (above) |
| `OPEN_LINK` | `0` | `1` opens each calendar meeting's link in a clean browser window before it starts (above) |
| `OPEN_LINK_BEFORE_MIN` | `1` | how many minutes before the start the link opens |
| `OPEN_BROWSER` | `Google Chrome` | the browser for `OPEN_LINK`, a Chromium one (`Microsoft Edge`, `Brave Browser`) |
| `POST_RECORDING` | empty | command run after each saved recording, with the `.mkv` as `$1` (see below) |
| `TRANSCRIBE_COMMAND` | empty | the engine of `transcribe.sh`: gets one track as `$1`, prints its text (see below) |
| `ON_ALARM` | empty | command run when an alarm goes off, with the reason as `$1` and the recording as `$2` (see below) |
| `PROJETOS_SINAL_*` | empty | report each recording to an office panel (see below) |

### After each recording

Every saved recording gets, next to it, a `.sha256` file in the format that
`shasum -a 256 -c` checks: evidence that the file was not changed afterwards.
Then, if `POST_RECORDING` is set, it runs with the file as `$1`; transcription
or a copy to another disk plug in here. Both run in the background, with their
output in `~/.ipsio/post-recording.log` (with the exit code); a failing command
never touches the video, and stopping a recording never waits for them. Each
recording is handed over once (stopping again does not re-run it), and the
10-second take of **Test now** never is. A cut file, whose duration ffprobe
cannot read (**FILE DOES NOT OPEN**), also gets its `.sha256` and goes to
`POST_RECORDING`: it is the one that most needs evidence.

    POST_RECORDING='~/bin/copy-to-backup.sh'

### Transcription (optional)

`transcribe.sh`, installed next to `ipsio.sh` in the app, is a transcriber
for the hook:

    POST_RECORDING='bash ~/Applications/Ipsio.app/Contents/Resources/transcribe.sh'
    TRANSCRIBE_COMMAND='~/bin/whisper-track.sh'

It transcribes each side on its own track, never the mix (on the mix two
people talking at once become one sentence): in a meeting, track 2 (the
computer: the others) and track 3 (the microphone: you); in a class, track 1.
Each track is taken out with `ffmpeg -map 0:a:N -c copy` (no re-encoding) into
a private work folder and handed to `TRANSCRIBE_COMMAND` as `$1` (Matroska
audio, `.mka`); the command prints the text. The result goes next to the
video, `<name>.transcript.md`, one section per side. If a side fails or comes
back empty, no transcript is written (one side alone would read as if only
the others, or only you, had spoken), `post-recording.log` says which side is
missing, and it exits 1. The original is only read. The engine is yours:
Ipsio sends no audio anywhere; a local Whisper, for example:

    #!/bin/bash
    # ~/bin/whisper-track.sh: one track in, its text out (whisper.cpp)
    w="$1.wav"; trap 'rm -f "$w"' EXIT
    ffmpeg -nostdin -v error -i "$1" -ar 16000 -ac 1 "$w" &&
      whisper-cli -m ~/models/ggml-large-v3-turbo.bin -l pt -nt -np -f "$w"

With a panel configured (below), a complete transcript becomes
`reuniao_transcrita`.

### When an alarm goes off

The yellow icon and the alert only help someone looking at the Mac. If
`ON_ALARM` is set, it runs on each alarm, once per episode, with the reason as
`$1` and the recording in progress as `$2`; a phone notification plugs in here.

| Reason (`$1`) | When |
|---|---|
| `silence` | 90 s in a row with no computer sound |
| `microphone` | 90 s in a row of a dead microphone, in meeting mode |
| `died` | the recorder stopped by itself (disk full, power, error) |
| `not_started` | a calendar meeting did not start recording (permission missing, or the start refused); `$2` is the meeting start, `2026-10-07_08-58` |
| `missed` | a calendar meeting passed while the app was not running (the Mac off, restarting, or nobody logged in); `$2` is the meeting start |
| `preflight` | 15 minutes before a calendar meeting, something that would refuse or cut its recording; `$2` is the meeting start |
| `open_failed` | with `OPEN_LINK=1`, the browser did not open a calendar meeting's link; `$2` is the meeting start |

It runs in the background, with its output and exit code in
`~/.ipsio/alarm.log`; a failing command changes nothing in the recording.
Without `ON_ALARM`, nothing runs. From Terminal, `ipsio alarm silence` fires
the command by hand, to test it.

    ON_ALARM='~/bin/notify-phone.sh'

### Reporting each recording to an office panel

Optional, for an office that runs a panel with a `/projetos/sinal` endpoint.
After the `.sha256` and before `POST_RECORDING`, each saved recording becomes
two measures (`tipo=operacao`): `reuniao_gravada` (1) and `minutos_gravados`.
A third, `reuniao_transcrita` (1), comes from `transcribe.sh` when every side of
the recording was transcribed, with the same `ref`: only the event, never the
text, which has no field in the signal.

| Key (conf or environment) | What it is |
|---|---|
| `PROJETOS_SINAL_URL` | the panel's base address; the signal goes to `<base>/projetos/sinal` |
| `PROJETOS_SINAL_SECRET` | sent in the `X-Projetos-Secret` header, through curl's stdin, never printed |
| `PROJETOS_SINAL_DESLIGADO` | `1` = kill switch: nothing is queued or sent |
| `PROJETOS_SINAL_SAL` | optional salt for `meta.caso_hash` (below) |

What never leaves: the file name, the title and the folder (a meeting name
may carry a person's name). The reference (`ref`) is the recording's SHA-256,
the same one in the `.sha256` file, in groups of 8 joined by `:`. Plain hex is
refused by the panel about one time in 18, because a run of 11 or 14 digits
reads as a CPF/CNPJ there. `idempotencia` is `ipsio:<metric>:<sha>`, so a
resend counts once. When the recording name holds a CNJ lawsuit number and
`PROJETOS_SINAL_SAL` is set, `meta.caso_hash` is `sha256(salt + the 20
digits)`, grouped the same way: the number itself never leaves, and the panel
finds the case by hashing its own list with the same salt. With no salt there
is no `caso_hash`.

Every signal is first written to `~/.ipsio/signals.jsonl` and then sent: 200
leaves the queue, 400 (refused) is dropped, anything else (no network, 403,
409, 5xx) stays for the next recording or for `ipsio signals`, which drains
the queue and says what is left. Without the address and the secret the queue
just grows. Every send, refusal and drop goes to `~/.ipsio/signals.log`. A
signal that fails never touches the video nor stops `POST_RECORDING`.

## Permissions and signing

The Screen Recording and Microphone permissions belong to the **app**, not to
Terminal, and macOS binds them to the signature's designated requirement.
Signed ad hoc, that requirement changes on every build and the permission
vanishes silently (the switch shows on in Settings and does nothing).
`certificate.sh` creates, once, a certificate that only exists on this Mac, and
the requirement becomes `identifier + certificate leaf`, stable across
updates. The certificate does not need to be marked as trusted. A ghost entry
from an old signature: remove it with "−" in Settings and turn it on again.

## What it does not solve

- It only records what happens **on this Mac**. A meeting opened on the phone
  comes out as a still screen and empty sound.
- A Mac that is off, asleep with the lid closed or with the session locked
  does not record (a locked screen records the lock screen).
- The volume keys may not act while the multi-output device is on; adjust the
  volume inside the meeting app.
- The signing key that `certificate.sh` creates sits in the System keychain,
  usable by `codesign` with no prompt (that is what lets an update re-sign
  unattended). A program already running on this Mac could sign itself as
  Ipsio and inherit its Screen Recording and Microphone permissions. A
  Developer ID certificate, or a prompt on every signature, would close it.

## Next

Transcription per track exists (`transcribe.sh`, above). Splitting the others
among several people, removing the speaker's echo from your track, and disk
cleanup (deleting the video after N days, keeping audio and transcript) are
designed in [`docs/DESIGN.md`](docs/DESIGN.md), with no code yet.

## Develop

    bash tests/test-ipsio.sh      # the script, with test doubles: runs on Linux and macOS
    bash tests/test-signals.sh    # the signal to an office panel, with a curl double (no network)
    bash tests/signal-mutants.sh  # plants defects in the signal; each must fail its bench
    swiftc -parse-as-library app/Schedule.swift tests/ScheduleTests.swift -o /tmp/t && /tmp/t
    swiftc -parse-as-library app/Engine/*.swift tests/EngineTests.swift -o /tmp/e && /tmp/e   # native engine
    bash tests/mutants.sh         # plants defects in the calendar and the engine; each must fail its bench

CI (GitHub Actions) runs `bash -n`, `shellcheck`, both benches, the mutants
and the app build on a real macOS runner.

Every recording rule lives in `ipsio.sh`; the app picks icon and alarm from
the machine line `#state key=value` that ends every script output, never from
the text, which changes with the language.

## License

[GPL-3.0](LICENSE).
