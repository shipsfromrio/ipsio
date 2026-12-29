#!/bin/bash
# test-ipsio.sh: test bench for ipsio.sh with doubles for ffmpeg,
# SwitchAudioSource, screencapture, df and friends. Runs on Linux (CI) and on
# the Mac, with no BlackHole, no screen and no permission at all. Exits 1 if any
# assertion fails.
#
# What it proves, and why each item exists:
# - preflight REFUSES with a verdict (fail closed), one case per refusal;
# - the microphone is found by EXACT name and in the audio section
#   ("Microphone" must not match "iPhone Microphone");
# - a microphone delivering digital silence, or no sample at all, becomes
#   microphone=DEAD at start, in level and at stop, without stopping the recording;
# - stop restores the sound output and summarizes the recording from the meter;
# - cut splits one recording per meeting at the exact second, by stream copy,
#   leaving the original untouched, and a cut 1 s off fails the bench (#16);
# - open-link closes old meeting tabs back to front before opening the link in
#   a new window, opens nothing when OPEN_LINK is off, and a copy of the script
#   that closes front to back, or ignores the switch, fails the bench (#20);
# - transcribe.sh, run by the POST_RECORDING hook, transcribes each side on its
#   own track, writes nothing when a side is missing (and a copy that would
#   fails the bench), and signals reuniao_transcrita without the text (#15);
# - every text key exists in both languages.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../ipsio.sh"
FAILS=0; TOTAL=0
ok() { TOTAL=$((TOTAL+1)); echo "ok   $1"; }
fail() { TOTAL=$((TOTAL+1)); FAILS=$((FAILS+1)); echo "FAIL $1"; [ -n "${2:-}" ] && printf '      %s\n' "$2"; }
has() { case "$2" in *"$3"*) ok "$1";; *) fail "$1" "expected '$3' in: $(printf '%s' "$2" | tr '\n' '|')";; esac; }
lacks() { case "$2" in *"$3"*) fail "$1" "did not expect '$3' in: $(printf '%s' "$2" | tr '\n' '|')";; *) ok "$1";; esac; }
same() { if [ "$2" = "$3" ]; then ok "$1"; else fail "$1" "expected [$3], got [$2]"; fi; }

# --------------------------------------------------------------- doubles ---
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/ipsio-test.XXXXXX")
trap 'pkill -f "sleep 1 while 1" 2>/dev/null; rm -rf "$ROOT"' EXIT
STUB="$ROOT/stub"; BIN="$ROOT/bin"; mkdir -p "$STUB" "$BIN"
export STUB

cat > "$BIN/ffmpeg" <<'EOF'
#!/bin/bash
# Double: lists devices from $STUB/devices; when recording, writes samples to
# the meter files (file=...) and stays alive until signalled.
for a in "$@"; do [ "$a" = "-list_devices" ] && { cat "$STUB/devices" >&2; exit 1; }; done
# Measuring a finished file (check, test): volumedetect answers and exits.
# Track 2 is the microphone; $STUB/vd and $STUB/vd_mic set the means.
case " $* " in *" volumedetect "*)
  v=$(cat "$STUB/vd" 2>/dev/null || echo -20.0); case " $* " in *" 0:a:2 "*) v=$(cat "$STUB/vd_mic" 2>/dev/null || echo -30.0);; esac
  printf '[Parsed_volumedetect_0] mean_volume: %s dB
[Parsed_volumedetect_0] max_volume: -3.0 dB
' "$v" >&2; exit 0;;
esac
# ffmpeg 9 ($STUB/ffmpeg9) refuses -thread_queue_size on an input.
[ -f "$STUB/ffmpeg9" ] && case " $* " in *" -thread_queue_size "*) echo "Error parsing options for input file" >&2; exit 1;; esac
case " $* " in *" anullsrc "*) exit 0;; esac
# Taking one audio track out (transcribe.sh): one line of arguments per call in
# $STUB/extract-args; the output holds "track N", N being the track taken.
case " $* " in *" -map 0:a:"*" -c copy "*)
  echo "$*" >> "$STUB/extract-args"
  for a in "$@"; do out="$a"; done
  printf 'track %s' "$(printf '%s\n' "$*" | sed -E 's/.*-map 0:a:([0-9]+).*/\1/')" > "$out"; exit 0;;
esac
# Cutting (cut): one line of arguments per call in $STUB/cut-args; writes the
# piece (the last argument) and exits. $STUB/cut_fail=N fails the Nth call.
case " $* " in *" -c copy "*)
  echo "$*" >> "$STUB/cut-args"
  n=$(wc -l < "$STUB/cut-args" | tr -d ' ')
  for a in "$@"; do out="$a"; done
  if [ "$(cat "$STUB/cut_fail" 2>/dev/null)" = "$n" ]; then printf 'half' > "$out"; exit 1; fi
  printf 'piece %s' "$n" > "$out"; exit 0;;
esac
echo "$*" > "$STUB/ffmpeg-args"
for a in "$@"; do
  # Pure bash, no fork per argument: forks are slow on some hosts, and stop
  # must not catch the double before it has written the meters.
  case "$a" in *.mkv) printf 'mkv' > "$a";; *file=*) ;; *) continue;; esac
  files=(); rest="$a"
  while [[ "$rest" =~ file=([^][\;,]+)(.*) ]]; do files+=("${BASH_REMATCH[1]}"); rest="${BASH_REMATCH[2]}"; done
  for f in "${files[@]}"; do
    v=; case "$f" in *level-mic) read -r v < "$STUB/mic";; *) read -r v < "$STUB/sys";; esac 2>/dev/null
    : > "$f"
    if [ -n "$v" ]; then for i in 1 2 3 4 5; do printf 'frame:%s pts:0 pts_time:%s\nlavfi.astats.Overall.RMS_level=%s\n' "$i" "$i" "$v" >> "$f"; done; fi
  done
done
echo "frame=  10 fps=12 time=00:00:05.00 bitrate=1k" >&2
# $STUB/slow_close: on SIGINT it keeps writing the file for 8 s, then marks it closed.
if [ -f "$STUB/slow_close" ]; then
  out=""; for a in "$@"; do case "$a" in *.mkv) out="$a";; esac; done
  export out
  exec perl -e '$SIG{INT}=sub{ for (1..8) { open(F,">>",$ENV{out}); print F "x"; close F; sleep 1 } open(F,">>",$ENV{out}); print F "closed"; close F; exit 0 }; $SIG{TERM}=sub{exit 0}; sleep 1 while 1'
fi
exec perl -e '$SIG{INT}=sub{exit 0}; $SIG{TERM}=sub{exit 0}; sleep 1 while 1'
EOF
cat > "$BIN/ffprobe" <<'EOF'
#!/bin/bash
# $STUB/no_duration: a cut file, whose duration ffprobe cannot read.
# $STUB/duration: the length of the file being cut (12.5 s otherwise).
# $STUB/audio_tracks: how many audio tracks the file has (3, a meeting, otherwise).
case "$*" in *"-select_streams a -show_entries stream=index"*) n=$(cat "$STUB/audio_tracks" 2>/dev/null || echo 3); i=0; while [ "$i" -lt "$n" ]; do echo "$i"; i=$((i+1)); done; exit 0;; esac
case "$*" in *format=duration*) [ -f "$STUB/no_duration" ] || cat "$STUB/duration" 2>/dev/null || echo 12.5;; *codec_name*) echo codec_name=aac;; esac
EOF
cat > "$BIN/SwitchAudioSource" <<'EOF'
#!/bin/bash
case "$*" in
  "-a -t output") cat "$STUB/outputs";;
  "-c -t output") cat "$STUB/current_output";;
  "-c -t input") cat "$STUB/input";;
  -t\ output\ -s\ *) printf '%s\n' "$4" > "$STUB/current_output";;
  "-a") cat "$STUB/outputs";;
esac
EOF
cat > "$BIN/screencapture" <<'EOF'
#!/bin/bash
[ -f "$STUB/no_permission" ] && exit 0
for a in "$@"; do d="$a"; done; printf 'png' > "$d"
EOF
cat > "$BIN/df" <<'EOF'
#!/bin/bash
printf 'Filesystem 1G-blocks Used Available Capacity Mounted\n/dev/x 900 100 %s 10%% /\n' "$(cat "$STUB/free")"
EOF
printf '#!/bin/bash\necho "Now drawing from '"'"'AC Power'"'"'"\n' > "$BIN/pmset"
printf '#!/bin/bash\nexit 0\n' > "$BIN/caffeinate"
printf '#!/bin/bash\nexit 0\n' > "$BIN/say"
# defaults: no system language; automatic login only when $STUB/autologin exists.
cat > "$BIN/defaults" <<'EOF'
#!/bin/bash
case "$*" in *autoLoginUser*) [ -f "$STUB/autologin" ] && exec cat "$STUB/autologin";; esac
exit 1
EOF
# ps: "-p PID -o args=" answers like the real one for the recorder double
# (an ffmpeg), or as a stranger when $STUB/foreign exists (pid reused).
# "-axo pid=,args=" lists $STUB/ps_list (every process, for doctor).
cat > "$BIN/ps" <<'EOF'
#!/bin/bash
[ "$1" = "-axo" ] && { cat "$STUB/ps_list" 2>/dev/null; exit 0; }
[ "$1" = "-p" ] || exit 1
kill -0 "$2" 2>/dev/null || exit 1
if [ -f "$STUB/foreign" ]; then echo "/usr/sbin/someone-else"; else echo "/opt/homebrew/bin/ffmpeg -nostdin"; fi
EOF
# date: a fixed minute when $STUB/now exists, so a name collision is not a race.
cat > "$BIN/date" <<'EOF'
#!/bin/bash
[ -f "$STUB/now" ] && [ "$1" = "+%Y-%m-%d_%H-%M" ] && exec cat "$STUB/now"
exec /bin/date "$@"
EOF
# curl: the office panel double (tests/test-signals.sh has the full bench).
# Keeps each body; answers $STUB/curl_code (200 by default; 000 = no network).
cat > "$BIN/curl" <<'EOF2'
#!/bin/bash
cat > /dev/null
prev=""; for a in "$@"; do [ "$prev" = "--data-binary" ] && { cat "${a#@}"; echo; } >> "$STUB/bodies"; prev="$a"; done
code=$(cat "$STUB/curl_code" 2>/dev/null || echo 200)
[ "$code" = 000 ] && { printf '000'; exit 7; }
printf '%s' "$code"
EOF2
# osascript and open (open-link): the browser. Listing its tabs answers
# $STUB/tabs ("window<TAB>tab<TAB>url" lines); every close and every open is one
# line in $STUB/browser-log, in the order they happened. $STUB/open_rc fails open.
cat > "$BIN/osascript" <<'EOF2'
#!/bin/bash
case "$*" in
  *"repeat with w"*) cat "$STUB/tabs" 2>/dev/null;;
  *"close tab "*) printf '%s\n' "$*" | sed -E 's/.*close tab ([0-9]+) of window ([0-9]+).*/close window \2 tab \1/' >> "$STUB/browser-log";;
esac
EOF2
cat > "$BIN/open" <<'EOF2'
#!/bin/bash
echo "open $*" >> "$STUB/browser-log"
exit "$(cat "$STUB/open_rc" 2>/dev/null || echo 0)"
EOF2
chmod +x "$BIN"/*

# scenario: clean state and a "good" Mac (everything present).
# It first waits for the previous scenario's background work (after_save:
# hash, panel signal, hook) to end. On the macOS runner that work outlived the
# wipe below and wrote a CLASS recording's signal into the next scenario's
# $STUB/bodies, so "a meeting recording is reported as a meeting" failed on a
# correct script (#11). Up to 30 s; a straggler past that fails the bench.
scenario() {
  local _i
  for _i in $(seq 1 60); do pgrep -f "$SCRIPT" >/dev/null 2>&1 || break; sleep 0.5; done
  if pgrep -f "$SCRIPT" >/dev/null 2>&1; then fail "the previous scenario's background work ends within 30 s" "$(pgrep -fl "$SCRIPT")"; fi
  rm -rf "${ROOT:?}/home" "${STUB:?}"/*; mkdir -p "$ROOT/home/.ipsio" "$STUB"
  cat > "$STUB/devices" <<'EOF'
[AVFoundation indev @ 0x1] AVFoundation video devices:
[AVFoundation indev @ 0x1] [0] FaceTime HD Camera
[AVFoundation indev @ 0x1] [1] Capture screen 0
[AVFoundation indev @ 0x1] AVFoundation audio devices:
[AVFoundation indev @ 0x1] [0] BlackHole 2ch
[AVFoundation indev @ 0x1] [1] iPhone Microphone
[AVFoundation indev @ 0x1] [2] MacBook Pro Microphone
EOF
  printf 'MacBook Pro Speakers\nBlackHole 2ch\nIpsio\n' > "$STUB/outputs"
  echo "MacBook Pro Speakers" > "$STUB/current_output"
  echo "MacBook Pro Microphone" > "$STUB/input"
  echo 500 > "$STUB/free"
  echo "-25.0" > "$STUB/sys"; echo "-55.0" > "$STUB/mic"
  conf
}
# run <subcommand> [VAR=value...]: the script with a bench HOME and PATH.
run() {
  local sub="$1"; shift
  env -i HOME="$ROOT/home" PATH="$BIN:/usr/bin:/bin" STUB="$STUB" TMPDIR="$ROOT" "$@" bash "$SCRIPT" "$sub" 2>&1
}
# run_args <subcommand> [args...]: the same, with arguments instead of variables.
run_args() { env -i HOME="$ROOT/home" PATH="$BIN:/usr/bin:/bin" STUB="$STUB" TMPDIR="$ROOT" bash "$SCRIPT" "$@" 2>&1; }
# conf [lines...]: the conf file; Portuguese unless a line sets UI_LANGUAGE.
conf() { { printf '%s\n' "$@"; case "$*" in *UI_LANGUAGE=*) ;; *) echo "UI_LANGUAGE='pt'";; esac; } > "$ROOT/home/.ipsio/conf"; }

# -------------------------------------------------------------- preflight ---
scenario; sed -i.bak '/BlackHole/d' "$STUB/devices"
has "no BlackHole refuses" "$(run start)" "verdict=NO_BLACKHOLE"

scenario; sed -i.bak '/Capture screen/d' "$STUB/devices"
has "no screen refuses" "$(run start)" "verdict=NO_SCREEN"

scenario; printf 'MacBook Pro Speakers\nBlackHole 2ch\n' > "$STUB/outputs"
has "missing output device refuses" "$(run start)" "verdict=MISSING_DEVICE"

scenario; conf "MODE='meeting'"; touch "$STUB/ffmpeg9"
has "a meeting starts with ffmpeg 9" "$(run start)" "verdict=RECORDING"
run stop >/dev/null
scenario; touch "$STUB/ffmpeg9"
has "a class starts with ffmpeg 9" "$(run start)" "verdict=RECORDING"
run stop >/dev/null

# ffmpeg 9 adds "  [uid:...]" after each name; ffmpeg 8 and older do not.
scenario; conf "MODE='meeting'"
sed -i.bak -E '/\[[0-9]+\] /s/$/  [uid:AB12-0001]/; s/(Capture screen 0)  \[uid.*/\1/' "$STUB/devices"
has "device names with an ffmpeg 9 uid are found" "$(run doctor)" "missing= ok=dir,ffmpeg,blackhole,screen,microphone,"
sed -i.bak 's/BlackHole 2ch  /BlackHole 2ch Copy  /; s/ MacBook Pro Microphone  / MacBook Pro Microphone [x]  /' "$STUB/devices"
has "with a uid the whole name still counts" "$(run doctor)" "missing=blackhole,microphone"

scenario; echo 3 > "$STUB/free"
has "disk below the minimum refuses" "$(run start)" "verdict=DISK_FULL free_gb=3"

scenario; touch "$STUB/no_permission"
has "no screen permission refuses" "$(run start)" "verdict=NO_PERMISSION"

scenario
has "state folder with a space refuses" "$(run start IPSIO_DIR="$ROOT/with space")" "verdict=INVALID_DIR"

scenario; conf "MODE='meeting'"; echo "BlackHole 2ch" > "$STUB/input"
has "meeting with the default input on BlackHole refuses" "$(run start)" "verdict=MICROPHONE_IS_BLACKHOLE"

scenario; conf "MODE='meeting'" "MICROPHONE='Microphone that does not exist'"
has "meeting with a missing microphone refuses" "$(run start)" "verdict=NO_MICROPHONE"

scenario; conf "MODE='meeting'" "MICROPHONE='Microphone'"
has "microphone by exact name (no substring match)" "$(run start)" "verdict=NO_MICROPHONE"

scenario; conf "MODE='class'" "MICROPHONE='Microphone that does not exist'"
lacks "class ignores the microphone" "$(run start)" "NO_MICROPHONE"
run stop >/dev/null

# ------------------------------------------------------ meeting, live mic ---
scenario; conf "MODE='meeting'"
S=$(run start)
has "meeting records" "$S" "verdict=RECORDING mode=meeting microphone=OK"
has "meeting opens the default input by the right index" "$(cat "$STUB/ffmpeg-args")" "-i :2"
same "each avfoundation input of a meeting has a deep queue (screen+sound, microphone)" "$(grep -o -- '-thread_queue_size 1024 -f avfoundation' "$STUB/ffmpeg-args" | wc -l | tr -d ' ')" "2"
has "meeting has a microphone meter" "$(cat "$STUB/ffmpeg-args")" "level-mic"
same "start switches the output to Ipsio's device" "$(cat "$STUB/current_output")" "Ipsio"
N=$(run level)
has "level in a meeting reports the microphone" "$N" "mic=-55.0 mic_silence=0"
S=$(run stop)
has "stop saves" "$S" "verdict=SAVED sound=OK"
has "stop summarizes the microphone" "$S" "microphone=OK"
same "stop restores the sound output" "$(cat "$STUB/current_output")" "MacBook Pro Speakers"
[ -f "$ROOT/home/.ipsio/pid" ] && fail "stop removes the pid file" || ok "stop removes the pid file"

# ------------------------------------------ after the save: hash and hook ---
# The app reads stop's output to the end: a hash or hook still holding that
# pipe would freeze it. The hook here sleeps on purpose; stop must not wait.
scenario
printf '#!/bin/bash\nsleep 6; printf %%s "$1" > "%s/hook-arg"\n' "$ROOT" > "$ROOT/hook.sh"; chmod +x "$ROOT/hook.sh"; rm -f "$ROOT/hook-arg"
conf "POST_RECORDING='$ROOT/hook.sh'"
run start >/dev/null; S=$(run stop)
if [ -e "$ROOT/hook-arg" ]; then fail "stop returns without waiting for the hook"; else ok "stop returns without waiting for the hook"; fi
F=$(printf '%s\n' "$S" | sed -n 's/^#state .* file=//p')
for _ in $(seq 1 40); do [ -e "$ROOT/hook-arg" ] && break; sleep 0.5; done
same "the hook gets the recording as \$1" "$(cat "$ROOT/hook-arg" 2>/dev/null)" "$F"
same "the .sha256 next to the recording matches it" "$(cat "$F.sha256" 2>/dev/null)" "$(openssl dgst -sha256 -r "$F" | awk '{print $1}')  $(basename "$F")"
has "the hook run is logged" "$(cat "$ROOT/home/.ipsio/post-recording.log")" "POST_RECORDING rc=0"
# R7 (#8): once hashed, the original, its .sha256 and its .start are read-only
# and the hash still checks; the start is ISO 8601 with the UTC offset.
[ -n "$(find "$F" -perm /222 2>/dev/null)" ] && fail "the saved recording is read-only" "$(ls -l "$F")" || ok "the saved recording is read-only"
[ -n "$(find "$F.sha256" -perm /222 2>/dev/null)" ] && fail "the .sha256 is read-only" || ok "the .sha256 is read-only"
[ -n "$(find "$F.start" -perm /222 2>/dev/null)" ] && fail "the .start is read-only" || ok "the .start is read-only"
(cd "$(dirname "$F")" && if command -v shasum >/dev/null 2>&1; then shasum -a 256 -c "$(basename "$F").sha256"; else sha256sum -c "$(basename "$F").sha256"; fi >/dev/null 2>&1) && ok "the hash still checks after the file is locked" || fail "the hash still checks after the file is locked"
grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}[+-][0-9]{2}:[0-9]{2}$' "$F.start" 2>/dev/null && ok "the .start holds the second the recording started, with its offset" || fail "the .start holds the second the recording started, with its offset" "$(cat "$F.start" 2>/dev/null)"

scenario; conf "POST_RECORDING='false'"
run start >/dev/null; S=$(run stop)
F=$(printf '%s\n' "$S" | sed -n 's/^#state .* file=//p')
for _ in $(seq 1 20); do grep -q 'rc=' "$ROOT/home/.ipsio/post-recording.log" 2>/dev/null && break; sleep 0.5; done
has "a failing hook is logged" "$(cat "$ROOT/home/.ipsio/post-recording.log")" "POST_RECORDING rc=1"
same "a failing hook leaves the video alone" "$(cat "$F")" "mkv"
[ -s "$F.sha256" ] && ok "the hash is written even when the hook fails" || fail "the hash is written even when the hook fails"

scenario
run start >/dev/null; S=$(run stop)
F=$(printf '%s\n' "$S" | sed -n 's/^#state .* file=//p')
for _ in $(seq 1 20); do [ -s "$F.sha256" ] && break; sleep 0.5; done
[ -s "$F.sha256" ] && ok "without a hook the hash is still written" || fail "without a hook the hash is still written"
grep -q POST_RECORDING "$ROOT/home/.ipsio/post-recording.log" 2>/dev/null && fail "no hook configured, nothing run" || ok "no hook configured, nothing run"

# The signal to the office panel: sent after the hash, never with the title,
# and a panel that is down neither touches the video nor stops the hook.
scenario; rm -f "$ROOT/hook-arg"
printf '#!/bin/bash
printf %%s "$1" > "%s/hook-arg"
' "$ROOT" > "$ROOT/hook.sh"; chmod +x "$ROOT/hook.sh"
conf "MODE='meeting'" "TITLE='Zqxwv call'" "POST_RECORDING='$ROOT/hook.sh'" "PROJETOS_SINAL_URL='http://panel.invalid'" "PROJETOS_SINAL_SECRET='FAKE-SECRET-zqv'"
run start >/dev/null; S=$(run stop)
for _ in $(seq 1 40); do grep -q 'sent minutos_gravados' "$ROOT/home/.ipsio/signals.log" 2>/dev/null && break; sleep 0.5; done
B=$(cat "$STUB/bodies" 2>/dev/null)
has "stop reports the recording to the panel" "$B" '"metrica":"reuniao_gravada","valor":1,'
has "stop reports its minutes (12.5 s from ffprobe)" "$B" '"metrica":"minutos_gravados","valor":0.2,'
has "a meeting recording is reported as a meeting" "$B" '"alvo":"reuniao","metrica":"reuniao_gravada"'
lacks "the title never reaches the panel" "$B" "Zqxwv"
for _ in $(seq 1 20); do [ -e "$ROOT/hook-arg" ] && break; sleep 0.5; done
[ -e "$ROOT/hook-arg" ] && ok "the hook still runs after the signal" || fail "the hook still runs after the signal"
scenario; rm -f "$ROOT/hook-arg"; echo 000 > "$STUB/curl_code"
conf "TITLE='Zqxwv call'" "POST_RECORDING='$ROOT/hook.sh'" "PROJETOS_SINAL_URL='http://panel.invalid'" "PROJETOS_SINAL_SECRET='FAKE-SECRET-zqv'"
run start >/dev/null; S=$(run stop)
has "a panel that is down does not change the verdict" "$S" "verdict=SAVED"
for _ in $(seq 1 20); do [ -e "$ROOT/hook-arg" ] && break; sleep 0.5; done
[ -e "$ROOT/hook-arg" ] && ok "a panel that is down does not stop the hook" || fail "a panel that is down does not stop the hook"
F=$(printf '%s
' "$S" | sed -n 's/^#state .* file=//p')
same "a panel that is down leaves the video alone" "$(cat "$F")" "mkv"
same "a panel that is down keeps both signals queued" "$(wc -l < "$ROOT/home/.ipsio/signals.jsonl" | tr -d ' ')" "2"

# A cut file (ffprobe reads no duration) is the one that most needs evidence:
# it gets its .sha256 and goes to the hook like any saved recording.
scenario; rm -f "$ROOT/hook-arg"; touch "$STUB/no_duration"
printf '#!/bin/bash\nprintf %%s "$1" > "%s/hook-arg"\n' "$ROOT" > "$ROOT/hook.sh"; chmod +x "$ROOT/hook.sh"
conf "POST_RECORDING='$ROOT/hook.sh'"
run start >/dev/null; S=$(run stop)
has "a file with no duration does not open" "$S" "verdict=DOES_NOT_OPEN"
F=$(printf '%s\n' "$S" | sed -n 's/^#state .* file=//p')
for _ in $(seq 1 40); do [ -e "$ROOT/hook-arg" ] && [ -s "$F.sha256" ] && break; sleep 0.5; done
same "a cut file gets its .sha256 too" "$(cat "$F.sha256" 2>/dev/null)" "$(openssl dgst -sha256 -r "$F" | awk '{print $1}')  $(basename "$F")"
same "a cut file is handed to the hook too" "$(cat "$ROOT/hook-arg" 2>/dev/null)" "$F"

# ON_ALARM: the app calls "alarm <reason> <file>" once per alarm; the hook runs
# in the background with the reason as $1 and the recording as $2.
scenario; rm -f "$ROOT/alarm-arg"
printf '#!/bin/bash\nsleep 3; printf "%%s|%%s" "$1" "$2" > "%s/alarm-arg"\n' "$ROOT" > "$ROOT/alarm.sh"; chmod +x "$ROOT/alarm.sh"
conf "ON_ALARM='$ROOT/alarm.sh'"
run start >/dev/null; F=$(cat "$ROOT/home/.ipsio/file")
S=$(run_args alarm silence)
has "alarm runs the hook" "$S" "verdict=ALARM reason=silence hook=1"
[ -e "$ROOT/alarm-arg" ] && fail "alarm returns without waiting for the hook" || ok "alarm returns without waiting for the hook"
for _ in $(seq 1 40); do [ -e "$ROOT/alarm-arg" ] && break; sleep 0.5; done
same "the alarm hook gets the reason and the recording" "$(cat "$ROOT/alarm-arg" 2>/dev/null)" "silence|$F"
for _ in $(seq 1 20); do grep -q 'rc=' "$ROOT/home/.ipsio/alarm.log" 2>/dev/null && break; sleep 0.5; done
has "the alarm hook run is logged" "$(cat "$ROOT/home/.ipsio/alarm.log" 2>/dev/null)" "ON_ALARM rc=0"
run stop >/dev/null; rm -f "$ROOT/alarm-arg"
run_args alarm died "$ROOT/cut.mkv" >/dev/null
for _ in $(seq 1 40); do [ -e "$ROOT/alarm-arg" ] && break; sleep 0.5; done
same "a dead recorder's alarm names the file the app passed" "$(cat "$ROOT/alarm-arg" 2>/dev/null)" "died|$ROOT/cut.mkv"
# #3 and #18: a meeting that did not start, or passed with the app down, has
# no file; the hook gets the meeting start instead.
rm -f "$ROOT/alarm-arg"; run_args alarm missed 2026-10-07_08-58 >/dev/null
for _ in $(seq 1 40); do [ -e "$ROOT/alarm-arg" ] && break; sleep 0.5; done
same "a missed meeting reaches the hook with its start" "$(cat "$ROOT/alarm-arg" 2>/dev/null)" "missed|2026-10-07_08-58"
rm -f "$ROOT/alarm-arg"; run_args alarm not_started 2026-10-07_10-00 >/dev/null
for _ in $(seq 1 40); do [ -e "$ROOT/alarm-arg" ] && break; sleep 0.5; done
same "a meeting that did not start reaches the hook" "$(cat "$ROOT/alarm-arg" 2>/dev/null)" "not_started|2026-10-07_10-00"
# #9: a red preflight 15 minutes before a calendar meeting, with its start.
rm -f "$ROOT/alarm-arg"; run_args alarm preflight 2026-10-07_19-00 >/dev/null
for _ in $(seq 1 40); do [ -e "$ROOT/alarm-arg" ] && break; sleep 0.5; done
same "a red preflight reaches the hook with the meeting start" "$(cat "$ROOT/alarm-arg" 2>/dev/null)" "preflight|2026-10-07_19-00"
# #18: with OPEN_LINK=1, a meeting link the browser did not open, with its start.
rm -f "$ROOT/alarm-arg"; S=$(run_args alarm open_failed 2026-10-07_14-00)
has "a link that did not open is an alarm" "$S" "verdict=ALARM reason=open_failed hook=1"
for _ in $(seq 1 40); do [ -e "$ROOT/alarm-arg" ] && break; sleep 0.5; done
same "a link that did not open reaches the hook with the meeting start" "$(cat "$ROOT/alarm-arg" 2>/dev/null)" "open_failed|2026-10-07_14-00"
# The mutant: a copy of the script without the reason must fail the case above.
if grep -qF '|preflight|open_failed) ;;' "$SCRIPT"; then
  sed 's/|preflight|open_failed) ;;/|preflight) ;;/' "$SCRIPT" > "$ROOT/ipsio-alarm-mutant.sh"
  S=$(env -i HOME="$ROOT/home" PATH="$BIN:/usr/bin:/bin" STUB="$STUB" TMPDIR="$ROOT" bash "$ROOT/ipsio-alarm-mutant.sh" alarm open_failed 2026-10-07_14-00 2>&1)
  case "$S" in *"verdict=ALARM reason=open_failed"*) fail "alarm: a script without open_failed fails the bench" "$S";; *) ok "alarm: a script without open_failed fails the bench";; esac
else
  fail "alarm: a script without open_failed fails the bench" "the reason list '|preflight|open_failed) ;;' is no longer in ipsio.sh"
fi
has "an unknown alarm is refused" "$(run_args alarm nonsense)" "verdict=BAD_ALARM"
scenario; conf "ON_ALARM='false'"
run_args alarm microphone >/dev/null
for _ in $(seq 1 20); do grep -q 'rc=' "$ROOT/home/.ipsio/alarm.log" 2>/dev/null && break; sleep 0.5; done
has "a failing alarm hook is logged" "$(cat "$ROOT/home/.ipsio/alarm.log" 2>/dev/null)" "ON_ALARM rc=1"
scenario
has "no alarm hook configured, the alarm says so" "$(run_args alarm silence)" "hook=0"
sleep 1
[ -e "$ROOT/home/.ipsio/alarm.log" ] && fail "no alarm hook configured, nothing run" || ok "no alarm hook configured, nothing run"
scenario; rm -f "$ROOT/alarm-arg"; conf "ON_ALARM='$ROOT/alarm.sh'"
has "an unknown alarm reason is refused" "$(run_args alarm whatever)" "verdict=BAD_ALARM"
sleep 4
[ -e "$ROOT/alarm-arg" ] && fail "an unknown alarm reason runs nothing" || ok "an unknown alarm reason runs nothing"

# The 90 s alarm: level counts the seconds of silence at the end of the meter
# (one sample per second); the app raises the alarm at 90 of them (checked
# below, in app/Ipsio.swift, which is AppKit and does not build here).
meter_lines() { for _ in $(seq 1 "$1"); do echo "lavfi.astats.Overall.RMS_level=$2"; done; }
scenario; run start >/dev/null
{ meter_lines 30 -20; meter_lines 89 -inf; } > "$ROOT/home/.ipsio/level"
has "89 s of silence at the end count as 89" "$(run level)" "verdict=NO_SOUND mode=class silence=89 "
meter_lines 1 -70 >> "$ROOT/home/.ipsio/level"
has "one more silent second counts as 90" "$(run level)" "verdict=NO_SOUND mode=class silence=90 "
meter_lines 1 -20 >> "$ROOT/home/.ipsio/level"
has "sound again resets the count" "$(run level)" "verdict=OK mode=class silence=0 "
run stop >/dev/null

# A file still being closed after SIGINT is waited for while it grows, not killed at 5 s.
scenario; touch "$STUB/slow_close"; run start >/dev/null
S=$(run stop); F=$(printf '%s
' "$S" | sed -n 's/^#state .* file=//p')
case "$(cat "$F" 2>/dev/null)" in *closed) ok "stop waits for a file that is still closing";; *) fail "stop waits for a file that is still closing" "$(cat "$F" 2>/dev/null)";; esac

# The state folder is created private (conf may hold a token).
scenario; rm -rf "$ROOT/home/.ipsio"; run start >/dev/null
case "$(uname)" in Darwin|Linux) same "start creates the state folder readable only by its owner" "$(ls -ld "$ROOT/home/.ipsio" | cut -c1-10)" "drwx------";; esac
run stop >/dev/null

# A meter that stops getting samples while ffmpeg lives is silence, not
# "measuring" forever nor the last good value.
scenario; run start >/dev/null
has "a fresh meter reads normally" "$(run level)" "verdict=OK"
touch -t 202001010000 "$ROOT/home/.ipsio/level"
S=$(run level)
has "a frozen meter is no sound" "$S" "verdict=NO_SOUND"
case "$S" in *"silence=0 "*) fail "a frozen meter counts its age as silence";; *) ok "a frozen meter counts its age as silence";; esac
run stop >/dev/null
scenario; : > "$STUB/sys"; run start >/dev/null
has "an empty meter in the first seconds is measuring" "$(run level)" "verdict=MEASURING"
touch -t 202001010000 "$ROOT/home/.ipsio/level" "$ROOT/home/.ipsio/pid"
has "an empty meter after 20 s is no sound" "$(run level)" "verdict=NO_SOUND"
run stop >/dev/null

# A second stop (the app runs one at launch when the output is stuck on
# Ipsio) must not save the last recording again nor re-run the hook on it.
scenario
printf '#!/bin/bash
echo run >> "%s/hook-count"
' "$ROOT" > "$ROOT/hook.sh"; chmod +x "$ROOT/hook.sh"; rm -f "$ROOT/hook-count"
conf "POST_RECORDING='$ROOT/hook.sh'"
run start >/dev/null; run stop >/dev/null; S=$(run stop)
has "a second stop says nothing was recording" "$S" "verdict=NOT_RECORDING"
for _ in $(seq 1 20); do [ -s "$ROOT/hook-count" ] && break; sleep 0.5; done; sleep 1
same "a second stop does not re-run the hook" "$(wc -l < "$ROOT/hook-count" 2>/dev/null | tr -d ' ')" "1"

# test: the 10 s take is measured, deleted, and never handed to the hook.
scenario; rm -f "$ROOT/hook-count"; conf "POST_RECORDING='$ROOT/hook.sh'"
S=$(run test)
has "test passes with sound on the take" "$S" "verdict=TEST_OK"
sleep 2
[ -e "$ROOT/hook-count" ] && fail "test does not run the hook on its take" || ok "test does not run the hook on its take"
[ -z "$(find "$ROOT/home" -name '*test*' 2>/dev/null)" ] && ok "test leaves no take nor .sha256 behind" || fail "test leaves no take nor .sha256 behind" "$(find "$ROOT/home" -name '*test*')"
scenario; echo "-inf" > "$STUB/vd"
has "test with a silent take says no sound" "$(run test)" "verdict=TEST_NO_SOUND"
scenario; conf "MODE='meeting'"; echo "-inf" > "$STUB/vd_mic"
has "test in meeting mode with a dead microphone says so" "$(run test)" "verdict=TEST_NO_MICROPHONE"

# check measures the file being recorded
scenario; run start >/dev/null
has "check measures the recording" "$(run check)" "verdict=OK mean=-20.0"
run stop >/dev/null

# ------------------------------------------ meeting, digitally silent mic ---
scenario; conf "MODE='meeting'"; echo "-inf" > "$STUB/mic"
S=$(run start)
has "a -inf microphone still records" "$S" "verdict=RECORDING"
has "a -inf microphone is DEAD at start" "$S" "microphone=DEAD"
has "start title says the microphone is dead" "$(printf '%s' "$S" | head -1)" "MICROFONE ESTÁ MUDO"
has "level counts the seconds of dead microphone" "$(run level)" "mic_silence=5"
S=$(run stop)
has "stop flags the dead microphone" "$S" "microphone=DEAD"
has "stop title says the microphone was dead" "$(printf '%s' "$S" | head -1)" "MICROFONE FICOU MUDO"

# ----------------------------------- meeting, microphone meter with no sample ---
scenario; conf "MODE='meeting'"; : > "$STUB/mic"
S=$(run start)
has "a silent microphone meter counts as DEAD (fail closed)" "$S" "microphone=DEAD"
has "level with a silent meter counts the whole time as dead" "$(run level)" "mic_silence=5"
run stop >/dev/null

# ------------------------------------------------------ class and overrides ---
scenario; conf "MODE='meeting'" "TITLE='Conf'"; echo "2026-01-02_03-04" > "$STUB/now"
S=$(run start IPSIO_MODE=class IPSIO_TITLE='Reunião: a/b')
has "IPSIO_MODE overrides the conf" "$S" "mode=class"
has "calendar title goes into the name, with no / or :" "$S" "Reunião- a-b.mkv"
lacks "class opens no microphone meter" "$(cat "$STUB/ffmpeg-args")" "level-mic"
same "the avfoundation input of a class has a deep queue" "$(grep -o -- '-thread_queue_size 1024 -f avfoundation' "$STUB/ffmpeg-args" | wc -l | tr -d ' ')" "1"
lacks "level in class says nothing about the microphone" "$(run level)" "mic="
run stop >/dev/null
S=$(run start IPSIO_TITLE='Reunião: a/b')
has "same minute and same title does not overwrite" "$S" "2026-01-02_03-04 Reunião- a-b (2).mkv"
run stop >/dev/null

scenario; echo "-inf" > "$STUB/sys"
run start >/dev/null
S=$(run stop)
has "an entirely silent recording is SILENT" "$S" "sound=SILENT"
has "title says silent" "$(printf '%s' "$S" | head -1)" "MAS MUDA"

scenario
has "already recording refuses a second start" "$(run start >/dev/null; run start)" "verdict=ALREADY_RECORDING"
run stop >/dev/null

# A pid file left by a power cut, its number now owned by another process:
# not "recording", start goes ahead, and stop never signals the stranger.
scenario
run start >/dev/null
P=$(cat "$ROOT/home/.ipsio/pid"); touch "$STUB/foreign"
has "a reused pid is not a recording" "$(run status)" "parado"
run stop >/dev/null
if kill -0 "$P" 2>/dev/null; then ok "stop does not kill a process that is not the recorder"; else fail "stop does not kill a process that is not the recorder" "pid $P was killed"; fi
kill "$P" 2>/dev/null; rm -f "$STUB/foreign"

# Meeting: the main meter reads the COMPUTER branch, never the mix (on the
# mix your voice would hide a silent BlackHole).
scenario; conf "MODE='meeting'"
run start >/dev/null
has "meeting meter reads the computer branch" "$(cat "$STUB/ffmpeg-args")" "[s3]asetnsamples"
# The label the meter reads must come from the split of the COMPUTER input,
# and the mix must never feed a meter (the old check looked for a "[met]"
# label that no version ever had, so it could not fail).
has "meeting meter's branch is split from the computer input" "$(cat "$STUB/ffmpeg-args")" "[0:a]aresample=48000:async=1000,aformat=channel_layouts=stereo,asplit=3[s1][s2][s3]"
lacks "meeting meter does not read the mix" "$(cat "$STUB/ffmpeg-args")" "[mix]asetnsamples"
lacks "the mix is not split into a meter" "$(cat "$STUB/ffmpeg-args")" "normalize=0,asplit"
# Track order is a contract for every tool that reads the file by index:
# 1 = mix, 2 = computer (the others), 3 = microphone (you).
has "meeting tracks are video, mix, computer, microphone, in that order" "$(cat "$STUB/ffmpeg-args")" "-map 0:v -map [mix] -map [s2] -map [m2] -c:v"
run stop >/dev/null

scenario; echo "Ipsio" > "$STUB/current_output"
run start >/dev/null; run stop >/dev/null
same "original output on Ipsio itself goes back to a real output" "$(cat "$STUB/current_output")" "MacBook Pro Speakers"

scenario; conf "UI_LANGUAGE='en'" "MODE='meeting'"; echo "-inf" > "$STUB/mic"
S=$(run start)
has "in English the title is in English" "$(printf '%s' "$S" | head -1)" "MICROPHONE IS DEAD"
has "in English the machine line is the same" "$S" "microphone=DEAD"
run stop >/dev/null

scenario; rm -f "$ROOT/home/.ipsio/conf"
has "with no conf and no system language, English" "$(run start)" "RECORDING"
run stop >/dev/null

# ------------------------------------------------------------------ doctor ---
# doctor runs every check without stopping at the first one, records nothing,
# and its exit code tells a complete setup from an incomplete one.
scenario
D=$(run doctor); rc=$?
has "doctor on a good Mac is SETUP_OK" "$D" "verdict=SETUP_OK mode=class missing= ok="
has "doctor names every item it found OK, by key" "$D" "ok=dir,ffmpeg,blackhole,screen,switchaudio,device,folder,disk,permission calendar=none"
same "doctor on a good Mac exits 0" "$rc" "0"
if [ -e "$ROOT/home/.ipsio/pid" ] || [ -e "$STUB/ffmpeg-args" ]; then fail "doctor records nothing"; else ok "doctor records nothing"; fi

scenario
has "doctor refuses a state folder that start would refuse" "$(run doctor IPSIO_DIR="$ROOT/with space")" "missing=dir"

scenario; sed -i.bak '/BlackHole/d' "$STUB/devices"; touch "$STUB/no_permission"
D=$(run doctor); rc=$?
has "doctor lists every missing item, not only the first" "$D" "missing=blackhole,permission"
has "doctor keeps the found items apart from the missing ones" "$D" "ok=dir,ffmpeg,screen,"
has "doctor explains the BlackHole item" "$D" "X   O driver de áudio BlackHole"
has "doctor explains the permission item" "$D" "X   O macOS não deixa"
same "doctor incomplete exits 1" "$rc" "1"

scenario; conf "MODE='meeting'"; echo "Headset" > "$STUB/input"
has "doctor in meeting mode checks the microphone" "$(run doctor)" "missing=microphone"

scenario; conf "MODE='meeting'"
has "doctor in meeting mode with a good microphone is OK" "$(run doctor)" "verdict=SETUP_OK mode=meeting missing= ok=dir,ffmpeg,blackhole,screen,microphone,"

scenario; printf 'MacBook Pro Speakers\n' > "$STUB/outputs"; echo 3 > "$STUB/free"
has "doctor checks the output device and the disk" "$(run doctor)" "missing=device,disk"

scenario; mkdir -p "$ROOT/bin2"; cp "$BIN"/* "$ROOT/bin2/"; rm -f "$ROOT/bin2/ffmpeg" "$ROOT/bin2/SwitchAudioSource"
D=$(run doctor PATH="$ROOT/bin2:/usr/bin:/bin")
if (PATH="$ROOT/bin2:/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin"; command -v ffmpeg >/dev/null 2>&1 || command -v SwitchAudioSource >/dev/null 2>&1); then ok "doctor without ffmpeg (skipped: this host has the real tools)"
else has "doctor without ffmpeg or SwitchAudioSource says so" "$D" "missing=ffmpeg,switchaudio"; fi

scenario; conf "MODE='meeting'"; mkdir -p "$ROOT/bin3"; cp "$BIN"/* "$ROOT/bin3/"; rm -f "$ROOT/bin3/SwitchAudioSource"
D=$(run doctor PATH="$ROOT/bin3:/usr/bin:/bin")
if (PATH="$ROOT/bin3:/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin"; command -v SwitchAudioSource >/dev/null 2>&1); then ok "doctor without SwitchAudioSource blames no microphone (skipped: this host has the real tools)"
else has "doctor without SwitchAudioSource blames no microphone" "$D" "missing=switchaudio "; fi

scenario; echo "https://example.com/x.ics" > "$ROOT/home/.ipsio/calendar.url"; conf "CALENDAR_COMMAND='true'" "UI_LANGUAGE='en'"
D=$(run doctor)
has "doctor reports the connected calendar sources" "$D" "calendar=ics,command"
scenario; conf "CALENDAR_MACOS='1'"
has "doctor counts the Mac's Calendar as a source" "$(run doctor)" "calendar=macos"
lacks "doctor never prints the calendar address" "$D" "example.com"
has "doctor speaks English when asked" "$D" "SETUP COMPLETE"

# doctor warns, never refuses: with automatic login off, a Mac that restarts
# waits at the login window and records nothing; another recorder alive can
# leave one of the two BlackHole readers silent.
scenario
D=$(run doctor); rc=$?
has "doctor warns when automatic login is off" "$D" "warn=autologin"
has "doctor explains the automatic login warning" "$D" "login automático está desligado"
same "a warning does not make the setup incomplete" "$rc" "0"
has "a warning is not a missing item" "$D" "verdict=SETUP_OK mode=class missing= "
# #9: the preflight sizes the disk for the meeting from these two.
has "doctor reports the free disk and the start's minimum" "$D" "free_gb=500 min_free_gb=20"
scenario; echo "someone" > "$STUB/autologin"
lacks "automatic login on, no warning" "$(run doctor)" "autologin"
printf '4242 /opt/homebrew/bin/ffmpeg -nostdin -f avfoundation -i 1:0 /tmp/x.mkv\n' > "$STUB/ps_list"
D=$(run doctor); rc=$?
has "doctor warns about another ffmpeg capturing" "$D" "warn=other_recorder"
has "doctor names the other recorder's pid" "$D" "pid 4242"
same "another recorder does not make the setup incomplete" "$rc" "0"
printf '777 /bin/bash /Users/x/bin/aula-grava.sh\n' > "$STUB/ps_list"
has "doctor warns about an older recording script" "$(run doctor)" "warn=other_recorder"
printf '888 /opt/homebrew/bin/ffmpeg -nostdin -hide_banner -f avfoundation -list_devices true -i\n999 /usr/bin/vim notes.txt\n' > "$STUB/ps_list"
lacks "a device listing or another program is not a recorder" "$(run doctor)" "other_recorder"
run start >/dev/null
printf '%s /opt/homebrew/bin/ffmpeg -nostdin -y -f avfoundation -i 1:0 x.mkv\n' "$(cat "$ROOT/home/.ipsio/pid")" > "$STUB/ps_list"
lacks "Ipsio's own recorder is not another recorder" "$(run doctor)" "other_recorder"
run stop >/dev/null
scenario; touch "$STUB/no_permission"
has "warnings ride along an incomplete setup" "$(run doctor)" "missing=permission ok=dir,ffmpeg,blackhole,screen,switchaudio,device,folder,disk calendar=none warn=autologin"

# --------------------------------------------------------------------- cut ---
# #16: one recording across back-to-back meetings becomes one file per
# meeting. The ffmpeg double writes down its arguments, so the bench proves the
# exact second of every cut, that nothing is re-encoded (-c copy, every track),
# that the original stays as it was, and, on a copy of the script whose cut is
# 1 s off, that it notices.
REC_DIR="$ROOT/home/Movies/Ipsio"
# cut_setup [start|name]: a saved recording, hashed and read-only, that started
# at 08:58:13 and lasted 2h30 (9000 s). "name": no .start, only the name.
cut_setup() {
  scenario; mkdir -p "$REC_DIR"; echo 9000.000000 > "$STUB/duration"
  O="$REC_DIR/2026-10-07_08-58 Rec.mkv"; printf 'original' > "$O"
  [ "${1:-start}" = start ] && echo "2026-10-07T08:58:13-03:00" > "$O.start"
  printf '%s  %s\n' "$(openssl dgst -sha256 -r "$O" | awk '{print $1}')" "$(basename "$O")" > "$O.sha256"
  chmod a-w "$O" "$O.sha256"; [ -e "$O.start" ] && chmod a-w "$O.start"
  OSUM=$(cat "$O.sha256")
}
sha_check() { (cd "$(dirname "$1")" && if command -v shasum >/dev/null 2>&1; then shasum -a 256 -c "$(basename "$1").sha256"; else sha256sum -c "$(basename "$1").sha256"; fi >/dev/null 2>&1); }
writable() { [ -n "$(find "$1" -perm /222 2>/dev/null)" ]; }
M1="2026-10-07 09:00 10:00 Alpha"; M2="2026-10-07 10:00 11:00 Beta: a/b"; M3="2026-10-07 11:00 11:30 Gamma"
CUT1="-nostdin -hide_banner -v error -n -ss 0 -to 3707 -i $REC_DIR/2026-10-07_08-58 Rec.mkv -map 0 -c copy -avoid_negative_ts make_zero $REC_DIR/2026-10-07_08-58 Alpha.mkv"
CUT2="-nostdin -hide_banner -v error -n -ss 3707 -to 7307 -i $REC_DIR/2026-10-07_08-58 Rec.mkv -map 0 -c copy -avoid_negative_ts make_zero $REC_DIR/2026-10-07_10-00 Beta- a-b.mkv"
CUT3="-nostdin -hide_banner -v error -n -ss 7307 -i $REC_DIR/2026-10-07_08-58 Rec.mkv -map 0 -c copy -avoid_negative_ts make_zero $REC_DIR/2026-10-07_11-00 Gamma.mkv"

cut_setup
S=$(run_args cut "$O" "$M1" "$M2" "$M3")
has "cut: three back-to-back meetings, three files" "$S" "#state verdict=CUT pieces=3 cuts=3707,7307 start_from=start"
has "cut: the verdict is in words first" "$(printf '%s\n' "$S" | head -1)" "CORTADO EM 3 ARQUIVOS"
same "cut: the first piece is 0 to 10:00:00 = 3707 s of a recording started at 08:58:13" "$(sed -n 1p "$STUB/cut-args")" "$CUT1"
same "cut: the second piece is 3707 to 7307 s (10:00 to 11:00)" "$(sed -n 2p "$STUB/cut-args")" "$CUT2"
same "cut: the last piece runs from 7307 s to the end" "$(sed -n 3p "$STUB/cut-args")" "$CUT3"
same "cut: every piece is a stream copy of every track, nothing re-encoded" "$(grep -c -- ' -map 0 -c copy ' "$STUB/cut-args")" "3"
lacks "cut: no encoder is ever named" "$(cat "$STUB/cut-args")" "-c:"
same "cut: each piece starts on its own wall clock (.start)" "$(cat "$REC_DIR/2026-10-07_08-58 Alpha.mkv.start" "$REC_DIR/2026-10-07_10-00 Beta- a-b.mkv.start" "$REC_DIR/2026-10-07_11-00 Gamma.mkv.start" 2>&1 | tr '\n' ' ')" "2026-10-07T08:58:13-03:00 2026-10-07T10:00:00-03:00 2026-10-07T11:00:00-03:00 "
P2="$REC_DIR/2026-10-07_10-00 Beta- a-b.mkv"
sha_check "$P2" && ok "cut: each piece has a .sha256 that checks" || fail "cut: each piece has a .sha256 that checks" "$(cat "$P2.sha256" 2>&1)"
writable "$P2" || writable "$P2.sha256" || writable "$P2.start" && fail "cut: each piece, its hash and its start are read-only" "$(ls -l "$P2"*)" || ok "cut: each piece, its hash and its start are read-only"
same "cut: the original keeps its content" "$(cat "$O")" "original"
same "cut: the original keeps its .sha256" "$(cat "$O.sha256")" "$OSUM"
sha_check "$O" && ok "cut: the original's hash still checks" || fail "cut: the original's hash still checks"
same "cut: the original keeps its .start" "$(cat "$O.start")" "2026-10-07T08:58:13-03:00"
writable "$O" && fail "cut: the original stays read-only" "$(ls -l "$O")" || ok "cut: the original stays read-only"
[ -f "$REC_DIR/2026-10-07_08-58 Rec.mkv" ] && ok "cut: the original's name is kept" || fail "cut: the original's name is kept"

# The mutant the issue asks for: the same script, its cut 1 s off. The bench
# must see it, or it is blind to the very error a cut can make.
MUT="$ROOT/ipsio-cut-1s.sh"
if grep -qF '+ rsec;' "$SCRIPT"; then
  sed 's/+ rsec;/+ rsec + 1;/' "$SCRIPT" > "$MUT"
  cut_setup
  env -i HOME="$ROOT/home" PATH="$BIN:/usr/bin:/bin" STUB="$STUB" TMPDIR="$ROOT" bash "$MUT" cut "$O" "$M1" "$M2" "$M3" >/dev/null 2>&1
  if [ "$(sed -n 1p "$STUB/cut-args")" = "$CUT1" ] || [ "$(sed -n 2p "$STUB/cut-args")" = "$CUT2" ]; then fail "cut: a cut 1 s off fails the bench" "$(cat "$STUB/cut-args")"
  elif [ -s "$STUB/cut-args" ]; then ok "cut: a cut 1 s off fails the bench"
  else fail "cut: a cut 1 s off fails the bench" "the mutant did not cut at all"; fi
else
  fail "cut: a cut 1 s off fails the bench" "the snippet '+ rsec;' is no longer in ipsio.sh"
fi

# No .start: the start comes from the name, to the minute (08:58:00).
cut_setup name
has "cut: without a .start, the name gives the start" "$(run_args cut "$O" "$M1" "$M2" "$M3")" "pieces=3 cuts=3720,7320 start_from=name"
# Overlap: the second meeting takes over at the first one's end, as the
# calendar does; a meeting inside another is no cut; one after the end is ignored.
cut_setup
has "cut: an overlapping meeting takes over at the first one's end" \
  "$(run_args cut "$O" "2026-10-07 09:00 10:15 A" "2026-10-07 10:00 11:00 B" "2026-10-07 10:20 10:40 Inside" "2026-10-07 13:00 14:00 Later")" "pieces=2 cuts=4607 "
cut_setup
has "cut: a gap between meetings stays with the first one" "$(run_args cut "$O" "2026-10-07 09:00 09:50 A" "2026-10-07 10:10 11:00 B")" "pieces=2 cuts=4307 "
# Lines as ipsio-calendar prints them, from stdin; and calendar.txt by default.
cut_setup
has "cut: reads ipsio-calendar lines from stdin" "$(printf '2026-10-07 09:00 - 10:00  Alpha  [list]\n2026-10-07 10:00 - 11:00  Beta  [ics]  https://meet.example/x\n' | run_args cut "$O" -)" "pieces=2 cuts=3707 "
[ -f "$REC_DIR/2026-10-07_10-00 Beta.mkv" ] && ok "cut: the name comes from the calendar line, not its source" || fail "cut: the name comes from the calendar line, not its source" "$(ls "$REC_DIR" | tr '\n' '|')"
cut_setup; printf '# comment\n%s\n%s\n' "$M1" "$M2" > "$ROOT/home/.ipsio/calendar.txt"
has "cut: with no meetings given it reads calendar.txt" "$(run_args cut "$O")" "pieces=2 cuts=3707 "
# Refusals cut nothing.
cut_setup
has "cut: a line not understood refuses the whole cut" "$(run_args cut "$O" "$M1" "tomorrow 9h Beta")" "verdict=BAD_ENTRY"
[ -e "$STUB/cut-args" ] && fail "cut: a refused cut runs no ffmpeg" || ok "cut: a refused cut runs no ffmpeg"
has "cut: one meeting is nothing to cut" "$(run_args cut "$O" "$M1" "2026-10-08 10:00 11:00 Next day")" "verdict=NOTHING_TO_CUT"
has "cut: a missing file" "$(run_args cut "$REC_DIR/none.mkv" "$M1" "$M2")" "verdict=NO_FILE"
printf 'x' > "$REC_DIR/screen.mkv"
has "cut: no .start and no date in the name refuses" "$(run_args cut "$REC_DIR/screen.mkv" "$M1" "$M2")" "verdict=NO_START"
touch "$STUB/no_duration"
has "cut: a file with no duration refuses" "$(run_args cut "$O" "$M1" "$M2")" "verdict=DOES_NOT_OPEN"
# ffmpeg failing on the second piece: no piece is left, the original is intact.
cut_setup; echo 2 > "$STUB/cut_fail"
has "cut: a failing ffmpeg is a failed cut" "$(run_args cut "$O" "$M1" "$M2" "$M3")" "verdict=CUT_FAILED"
same "cut: a failed cut leaves only the original" "$(ls "$REC_DIR" | tr '\n' '|')" "2026-10-07_08-58 Rec.mkv|2026-10-07_08-58 Rec.mkv.sha256|2026-10-07_08-58 Rec.mkv.start|"
sha_check "$O" && ok "cut: a failed cut leaves the original's hash checking" || fail "cut: a failed cut leaves the original's hash checking"
cut_setup; conf "UI_LANGUAGE='en'"
has "cut speaks English too" "$(run_args cut "$O" "$M1" "$M2")" "CUT INTO 2 FILES"

# -------------------------------------------------------------- open-link ---
# #20: a calendar meeting opens in a clean browser window. Old meeting tabs are
# closed BACK TO FRONT (the browser numbers tabs by position: closing tab 2
# first turns tab 3 into tab 2 and the wrong tab goes), and with OPEN_LINK off
# nothing is opened or closed. The osascript and open doubles write down every
# close and open, in order.
LINK="https://meet.google.com/abc-defg-hij"
# Window 1: mail, an old Meet, the docs, an old Zoom. Window 2: an old Teams,
# a search. Window 3: an old Webex alone.
open_setup() {
  scenario
  printf '1\t1\thttps://mail.google.com/mail/u/0/\n1\t2\thttps://meet.google.com/old-room-xyz\n1\t3\thttps://docs.example.com/d/1\n1\t4\thttps://us02web.zoom.us/j/123456789?pwd=x\n2\t1\thttps://teams.microsoft.com/l/meetup-join/19%%3ameeting_a\n2\t2\thttps://www.google.com/search?q=meet\n3\t1\thttps://acme.webex.com/meet/someone\n' > "$STUB/tabs"
}
BACK_TO_FRONT="close window 3 tab 1|close window 2 tab 1|close window 1 tab 4|close window 1 tab 2|open -na Google Chrome --args --new-window $LINK|"
open_setup; conf "OPEN_LINK='1'"
S=$(run_args open-link "$LINK")
has "open-link: opens the meeting and says how many tabs it closed" "$S" "#state verdict=OPENED opened=1 closed=4"
same "open-link: old meeting tabs closed back to front, then the link in a new window" "$(tr '\n' '|' < "$STUB/browser-log")" "$BACK_TO_FRONT"
has "open-link: the verdict is in words first" "$(printf '%s\n' "$S" | head -1)" "REUNIÃO ABERTA"
# Off (the default, and anything but 1): nothing opened, nothing closed.
open_setup
has "open-link: off by default" "$(run_args open-link "$LINK")" "#state verdict=OPEN_LINK_OFF opened=0 closed=0"
[ -e "$STUB/browser-log" ] && fail "open-link: off opens and closes nothing" "$(tr '\n' '|' < "$STUB/browser-log")" || ok "open-link: off opens and closes nothing"
open_setup; conf "OPEN_LINK='yes'"
run_args open-link "$LINK" >/dev/null
[ -e "$STUB/browser-log" ] && fail "open-link: only OPEN_LINK=1 turns it on" "$(tr '\n' '|' < "$STUB/browser-log")" || ok "open-link: only OPEN_LINK=1 turns it on"
# The same room already open (someone joined early) is kept, and not opened twice.
open_setup; conf "OPEN_LINK='1'"; printf '2\t3\thttps://MEET.google.com/abc-defg-hij?authuser=0\n' >> "$STUB/tabs"
has "open-link: the same meeting already open is kept" "$(run_args open-link "$LINK")" "#state verdict=ALREADY_OPEN opened=0 closed=4"
lacks "open-link: the meeting already open is neither closed nor opened again" "$(cat "$STUB/browser-log")" "tab 3"
lacks "open-link: no second window for a meeting already open" "$(cat "$STUB/browser-log")" "open -na"
# Not a meeting link: nothing opened or closed.
open_setup; conf "OPEN_LINK='1'"
has "open-link: refuses what is not a meeting link" "$(run_args open-link "file:///etc/passwd")" "verdict=BAD_LINK"
has "open-link: refuses a meeting look-alike" "$(run_args open-link "https://meet.google.com.evil.example/abc-defg-hij")" "verdict=BAD_LINK"
[ -e "$STUB/browser-log" ] && fail "open-link: a refused link opens and closes nothing" || ok "open-link: a refused link opens and closes nothing"
# Browser not running: nothing to close, the link still opens.
open_setup; conf "OPEN_LINK='1'"; rm -f "$STUB/tabs"
has "open-link: with the browser closed it just opens" "$(run_args open-link "$LINK")" "verdict=OPENED opened=1 closed=0"
open_setup; conf "OPEN_LINK='1'" "OPEN_BROWSER='Microsoft Edge'" "UI_LANGUAGE='en'"; echo 1 > "$STUB/open_rc"
S=$(run_args open-link "$LINK")
has "open-link: a browser that does not open is said" "$S" "verdict=OPEN_FAILED opened=0 closed=4"
has "open-link: OPEN_BROWSER picks the browser" "$(cat "$STUB/browser-log")" "open -na Microsoft Edge --args --new-window $LINK"
has "open-link speaks English too" "$S" "COULD NOT OPEN THE MEETING"
# The mutants the issue asks for, on copies of the script: closing front to
# back, and opening with the switch off, must each fail the bench.
MUT="$ROOT/ipsio-open-mutant.sh"
if grep -qF 'sort -k1,1nr -k2,2nr' "$SCRIPT"; then
  sed 's/sort -k1,1nr -k2,2nr/sort -k1,1n -k2,2n/' "$SCRIPT" > "$MUT"
  open_setup; conf "OPEN_LINK='1'"
  env -i HOME="$ROOT/home" PATH="$BIN:/usr/bin:/bin" STUB="$STUB" TMPDIR="$ROOT" bash "$MUT" open-link "$LINK" >/dev/null 2>&1
  if [ "$(tr '\n' '|' < "$STUB/browser-log" 2>/dev/null)" = "$BACK_TO_FRONT" ]; then fail "open-link: closing front to back fails the bench" "$(tr '\n' '|' < "$STUB/browser-log")"
  elif grep -q '^close' "$STUB/browser-log" 2>/dev/null; then ok "open-link: closing front to back fails the bench"
  else fail "open-link: closing front to back fails the bench" "the mutant closed nothing"; fi
else
  fail "open-link: closing front to back fails the bench" "the snippet 'sort -k1,1nr -k2,2nr' is no longer in ipsio.sh"
fi
if grep -qF 'if [ "${OPEN_LINK:-0}" != 1 ]; then' "$SCRIPT"; then
  sed 's/if \[ "${OPEN_LINK:-0}" != 1 \]; then/if false; then/' "$SCRIPT" > "$MUT"
  open_setup
  env -i HOME="$ROOT/home" PATH="$BIN:/usr/bin:/bin" STUB="$STUB" TMPDIR="$ROOT" bash "$MUT" open-link "$LINK" >/dev/null 2>&1
  [ -e "$STUB/browser-log" ] && ok "open-link: opening with the switch off fails the bench" || fail "open-link: opening with the switch off fails the bench" "the mutant opened nothing"
else
  fail "open-link: opening with the switch off fails the bench" "the OPEN_LINK switch is no longer in ipsio.sh"
fi

# ------------------------------------------------------------- transcribe ---
# #15: transcribe.sh, from the POST_RECORDING hook, takes each side out of its
# own track (ffmpeg -map 0:a:N -c copy: meeting 0:a:1 = the others, 0:a:2 =
# you; class 0:a:0) and hands it to the engine (TRANSCRIBE_COMMAND, a double
# here that answers "spoken words zqxw on track N"). A transcript missing a side
# is never written, and the panel signal gets the event, never the text.
TRANSCRIBER="$HERE/../transcribe.sh"
cat > "$ROOT/engine.sh" <<'EOF2'
#!/bin/bash
# Engine double: $STUB/engine_fail or $STUB/engine_empty name the track
# ("track 2") it fails on or answers nothing for.
c=$(cat "$1"); echo "$c" >> "$STUB/engine-log"
[ "$(cat "$STUB/engine_fail" 2>/dev/null)" = "$c" ] && exit 3
[ "$(cat "$STUB/engine_empty" 2>/dev/null)" = "$c" ] && exit 0
echo "spoken words zqxw on $c"
EOF2
chmod +x "$ROOT/engine.sh"
# tr_setup: a saved meeting recording, hashed and read-only, and a conf with the
# engine and a panel (the curl double keeps every body in $STUB/bodies).
tr_setup() {
  scenario; mkdir -p "$REC_DIR"
  conf "TRANSCRIBE_COMMAND='$ROOT/engine.sh'" "PROJETOS_SINAL_URL='http://panel.invalid'" "PROJETOS_SINAL_SECRET='s3cr3t'"
  TF="$REC_DIR/2026-10-07_09-00 Zqxwv Meeting.mkv"; TT="$REC_DIR/2026-10-07_09-00 Zqxwv Meeting.transcript.md"
  printf 'recording' > "$TF"
  printf '%s  %s\n' "$(openssl dgst -sha256 -r "$TF" | awk '{print $1}')" "$(basename "$TF")" > "$TF.sha256"
  chmod a-w "$TF" "$TF.sha256"; TSUM=$(awk '{print $1}' "$TF.sha256")
}
tr_run() { env -i HOME="$ROOT/home" PATH="$BIN:/usr/bin:/bin" STUB="$STUB" TMPDIR="$ROOT" IPSIO_SCRIPT="$SCRIPT" bash "${2:-$TRANSCRIBER}" "$1" 2>&1; }
OTHERS_PT="## Os outros (som do computador, faixa 2)"; ME_PT="## Você (microfone, faixa 3)"

tr_setup
S=$(tr_run "$TF")
has "transcribe: a meeting is transcribed, both sides" "$S" "#state verdict=TRANSCRIBED mode=meeting sides=2"
same "transcribe: each side is its own track, copied (0:a:1 the others, 0:a:2 you), never the mix" \
  "$(sed -E 's/.*(-map 0:a:[0-9]+ -c copy).*/\1/' "$STUB/extract-args" | tr '\n' '|')" "-map 0:a:1 -c copy|-map 0:a:2 -c copy|"
same "transcribe: the engine runs once per side" "$(tr '\n' '|' < "$STUB/engine-log")" "track 1|track 2|"
T=$(cat "$TT" 2>/dev/null)
has "transcribe: the others' side, from track 2" "$T" "$OTHERS_PT

spoken words zqxw on track 1"
has "transcribe: your side, from track 3" "$T" "$ME_PT

spoken words zqxw on track 2"
B=$(cat "$STUB/bodies" 2>/dev/null)
has "transcribe: the panel gets reuniao_transcrita" "$B" '"metrica":"reuniao_transcrita","valor":1,'
has "transcribe: with the recording's own ref and idempotencia" "$B" "\"idempotencia\":\"ipsio:reuniao_transcrita:$TSUM\""
has "transcribe: a meeting is alvo reuniao" "$B" '"alvo":"reuniao"'
lacks "transcribe: the transcript text never goes in the signal" "$B" "zqxw"
lacks "transcribe: the title never goes in the signal" "$B" "Zqxwv"
same "transcribe: the original is untouched" "$(cat "$TF")" "recording"
[ -n "$(find "$TF" -perm /222 2>/dev/null)" ] && fail "transcribe: the original stays read-only" || ok "transcribe: the original stays read-only"
same "transcribe: the work folder is cleaned up" "$(find "$ROOT/home/.ipsio" -name 'transcribe.*' | wc -l | tr -d ' ')" "0"
# One side missing: the engine fails on yours, or answers nothing for theirs.
tr_setup; echo "track 2" > "$STUB/engine_fail"
has "transcribe: your side failing leaves it incomplete" "$(tr_run "$TF")" "#state verdict=TRANSCRIPT_INCOMPLETE mode=meeting missing=me sides=1"
[ -e "$TT" ] && fail "transcribe: no transcript is written without your side" "$(cat "$TT")" || ok "transcribe: no transcript is written without your side"
lacks "transcribe: an incomplete transcript is not signalled" "$(cat "$STUB/bodies" 2>/dev/null)" "reuniao_transcrita"
tr_setup; echo "track 1" > "$STUB/engine_empty"
has "transcribe: no text for the others leaves it incomplete" "$(tr_run "$TF")" "missing=others"
[ -e "$TT" ] && fail "transcribe: no transcript is written without the others' side" || ok "transcribe: no transcript is written without the others' side"
# The mutant the issue asks for: a transcriber that writes what it has even
# with a side missing must fail the bench.
MUT="$ROOT/transcribe-one-side.sh"
if grep -qF 'if [ -n "$missing" ]; then' "$TRANSCRIBER"; then
  sed 's/if \[ -n "\$missing" \]; then/if false; then/' "$TRANSCRIBER" > "$MUT"
  tr_setup; echo "track 2" > "$STUB/engine_fail"; tr_run "$TF" "$MUT" >/dev/null
  if [ -e "$TT" ]; then ok "transcribe: a transcript missing one side fails the bench"
  else fail "transcribe: a transcript missing one side fails the bench" "the mutant wrote: $(cat "$TT" 2>/dev/null | tr '\n' '|')"; fi
else
  fail "transcribe: a transcript missing one side fails the bench" "the snippet 'if [ -n \"\$missing\" ]; then' is no longer in transcribe.sh"
fi
# Class: one track, the computer, alvo aula.
tr_setup; echo 1 > "$STUB/audio_tracks"; conf "TRANSCRIBE_COMMAND='$ROOT/engine.sh'" "PROJETOS_SINAL_URL='http://panel.invalid'" "PROJETOS_SINAL_SECRET='s3cr3t'" "UI_LANGUAGE='en'"
has "transcribe: a class has one side, the computer" "$(tr_run "$TF")" "verdict=TRANSCRIBED mode=class sides=1"
has "transcribe: from track 0:a:0" "$(cat "$STUB/extract-args")" "-map 0:a:0 -c copy"
has "transcribe: headings in English too" "$(cat "$TT")" "## Computer sound (track 1)"
has "transcribe: a class is alvo aula" "$(cat "$STUB/bodies")" '"alvo":"aula"'
# Refusals.
tr_setup; echo 2 > "$STUB/audio_tracks"
has "transcribe: a layout Ipsio does not record is refused" "$(tr_run "$TF")" "verdict=UNKNOWN_TRACKS tracks=2"
tr_setup; conf
has "transcribe: without TRANSCRIBE_COMMAND nothing runs" "$(tr_run "$TF")" "verdict=NO_ENGINE"
[ -e "$STUB/extract-args" ] && fail "transcribe: without an engine no track is taken out" || ok "transcribe: without an engine no track is taken out"
tr_setup; conf "TRANSCRIBE_COMMAND='$ROOT/engine.sh'" "PROJETOS_SINAL_DESLIGADO='1'"
has "transcribe: the panel's kill switch does not stop the transcript" "$(tr_run "$TF")" "verdict=TRANSCRIBED"
[ -e "$STUB/bodies" ] && fail "transcribe: the kill switch sends nothing" || ok "transcribe: the kill switch sends nothing"
# Through the hook: a meeting recorded and stopped is transcribed by itself.
scenario; conf "MODE='meeting'" "TRANSCRIBE_COMMAND='$ROOT/engine.sh'" "POST_RECORDING='bash $TRANSCRIBER'"
run start >/dev/null; S=$(run stop)
F=$(printf '%s\n' "$S" | sed -n 's/^#state .* file=//p')
for _ in $(seq 1 40); do [ -e "${F%.*}.transcript.md" ] && break; sleep 0.5; done
has "transcribe: the POST_RECORDING hook transcribes each saved meeting" "$(cat "${F%.*}.transcript.md" 2>/dev/null)" "$ME_PT"
has "transcribe: its run goes to the hook's log" "$(cat "$ROOT/home/.ipsio/post-recording.log" 2>/dev/null)" "verdict=TRANSCRIBED"

# ---------------------------------------------------------- pure functions ---
# shellcheck source=/dev/null
IPSIO_ONLY_FUNCTIONS=1 HOME="$ROOT/home" . "$SCRIPT"
same "classify -inf" "$(classify -inf)" "NO_SOUND"
same "classify -70" "$(classify -70)" "NO_SOUND"
same "classify -40" "$(classify -40)" "LOW"
same "classify -20" "$(classify -20)" "OK"
same "classify -5" "$(classify -5)" "LOUD"
sample() { for v in "$@"; do printf 'lavfi.astats.Overall.RMS_level=%s\n' "$v"; done; }
sample -20 -20 -20 -20 -20 -20 -20 -20 -20 -inf > "$ROOT/a"
same "10% silence is OK" "$(sound_summary "$ROOT/a")" "OK 10 -20.0"
sample -20 -20 -20 -20 -20 -inf -inf -inf -inf -inf > "$ROOT/a"
same "50% silence is GAPS" "$(sound_summary "$ROOT/a")" "GAPS 50 -20.0"
sample -inf -inf -inf -inf -inf -inf -inf -inf -inf -20 > "$ROOT/a"
same "90% silence is SILENT" "$(sound_summary "$ROOT/a")" "SILENT 90 -20.0"
: > "$ROOT/a"
same "no samples is NO_MEASURE" "$(sound_summary "$ROOT/a")" "NO_MEASURE 0 -99"
sample -60 -62 -58 -70 > "$ROOT/a"
same "room noise (-60) is NOT a dead microphone" "$(mic_summary "$ROOT/a")" "OK 0"
sample -inf -91 -85 -inf > "$ROOT/a"
same "below -80 is a dead microphone" "$(mic_summary "$ROOT/a")" "DEAD 100"
sample -30 -inf -inf -inf > "$ROOT/a"
same "trailing_silence counts only the end" "$(trailing_silence "$ROOT/a" -80)" "3"

# --------------------------------------------------------------- languages ---
EN=$(awk '/if \[ "\$L" = "en" \]; then case/{f=1;next} /esac; else case/{f=0} f && /^    [a-z_]+\)/{sub(/^ +/,""); sub(/\).*/,""); print}' "$SCRIPT" | sort)
PT=$(awk '/esac; else case/{f=1;next} /esac; fi/{f=0} f && /^    [a-z_]+\)/{sub(/^ +/,""); sub(/\).*/,""); print}' "$SCRIPT" | sort)
same "the same text keys in pt and en" "$EN" "$PT"
USED=$(grep -oE '(^|[;( ])t [a-z_]+' "$SCRIPT" | sed -E 's/.*t //' | sort -u)
MISSING=$(comm -23 <(printf '%s\n' "$USED") <(printf '%s\n' "$PT"))
same "every key used exists" "$MISSING" ""
[ "$(printf '%s\n' "$PT" | wc -l)" -gt 40 ] && ok "key extraction found the block" || fail "key extraction found the block"

# ------------------------------------------------------------------ popups ---
# A popup opened inside a DispatchQueue.main block holds the main queue until
# the click, and the calendar's next meetings never start (measured 05/10/2026).
# runModal may only live in modal() (which opens through perform(selector)) or
# in an action fired straight by a menu click.
APP="$HERE/../app/Ipsio.swift"
BAD=$(awk '/func [A-Za-z]+\(/{ match($0, /func [A-Za-z]+/); f=substr($0, RSTART+5, RLENGTH-5) }
  /runModal\(\)/ && f !~ /^(modal|doTitle|doFolder|doConnectCalendar|connectICal)$/ { print f ":" NR }' "$APP")
same "popups open only through modal() or a menu click" "$BAD" ""
grep -q 'perform(#selector(self.runPendingModal)' "$APP" && ok "modal() opens through perform(selector)" || fail "modal() opens through perform(selector)"

# ------------------------------------------------------------ app alarms ---
# The app is AppKit and does not build on Linux, so these read its source: the
# silence alarm fires at 90 s in a row (computer sound and microphone alike),
# and each alarm, once per episode, hands its reason to ON_ALARM; so do a
# calendar meeting that did not start and one missed while the app was down.
grep -qE '^ +let silenceThreshold = 90$' "$APP" && ok "the silence alarm threshold is 90 s" || fail "the silence alarm threshold is 90 s"
grep -qF 'let alarm = verdict == "NO_SOUND" && silentSeconds >= silenceThreshold' "$APP" && ok "the sound alarm fires at the threshold, not after it" || fail "the sound alarm fires at the threshold, not after it"
grep -qF 'let micAlarm = meeting && micSilence >= silenceThreshold' "$APP" && ok "the microphone alarm fires at the threshold" || fail "the microphone alarm fires at the threshold"
HOOKS=$(awk '/func [A-Za-z]+\(/{ match($0, /func [A-Za-z]+/); f=substr($0, RSTART+5, RLENGTH-5) }
  /hookAlarm\("/{ match($0, /hookAlarm\("[a-z_]+"/); print f ":" substr($0, RSTART+11, RLENGTH-12) }' "$APP" | tr '\n' ' ')
same "ON_ALARM is called by the watcher, each level alarm and the calendar" "$HOOKS" "tick:died applyLevel:silence applyLevel:microphone reportMissed:missed startCalendar:not_started startCalendar:not_started preflightCalendar:preflight openLinkCalendar:open_failed "
# #9: the preflight runs on the tick right after the calendar decision, and
# the doctor it runs is in the mode the calendar records in.
grep -A1 '^        decideCalendar()$' "$APP" | grep -qF 'preflightCalendar()' && ok "the preflight runs on every tick" || fail "the preflight runs on every tick"
grep -qF 'self.run("doctor", env: ["IPSIO_MODE": mode])' "$APP" && ok "the preflight doctor runs in the calendar's mode" || fail "the preflight doctor runs in the calendar's mode"
# #20: the app opens the link only with OPEN_LINK=1, on every tick, through
# the script (whose closing order the bench above proves).
grep -A1 '^        preflightCalendar()$' "$APP" | grep -qF 'openLinkCalendar()' && ok "open-link is decided on every tick" || fail "open-link is decided on every tick"
grep -A1 'func openLinkCalendar() {' "$APP" | grep -qF 'guard readConf()["OPEN_LINK"] == "1" else { return }' && ok "the app opens no link unless OPEN_LINK=1" || fail "the app opens no link unless OPEN_LINK=1"
grep -A1 'DispatchQueue.global().async {' "$APP" | grep -qF 'let r = self.run("open-link", [m.link])' && ok "the app opens the link through ipsio.sh open-link, off the main thread" || fail "the app opens the link through ipsio.sh open-link, off the main thread"
# #18: OPEN_FAILED must reach a person (alert) and ON_ALARM, not only the
# script's log line. open_failed_heard <app source>: openLinkCalendar reads the
# verdict and, on OPEN_FAILED, runs the hook and the alert. The real app passes;
# a copy that only runs open-link (the code before #18) must fail.
open_failed_heard() {
  local f; f=$(awk '/func openLinkCalendar\(\)/{on=1} on&&/^    }$/{print; exit} on' "$1")
  printf '%s\n' "$f" | grep -qF 'guard s.state["verdict"] == "OPEN_FAILED" else { return }' &&
  printf '%s\n' "$f" | grep -qF 'self.hookAlarm("open_failed", file: Schedule.stamp(m.start))' &&
  printf '%s\n' "$f" | grep -qF 'self.alert(s.title, m.title + "\n" + s.body)'
}
open_failed_heard "$APP" && ok "a link that did not open gives the alert and the open_failed alarm" || fail "a link that did not open gives the alert and the open_failed alarm"
awk '/func openLinkCalendar\(\)/{on=1} on&&/DispatchQueue.global\(\).async \{$/{print "        DispatchQueue.global().async { _ = self.run(\"open-link\", [m.link]) }"; skip=1; next}
  skip&&/^    }$/{skip=0; on=0} skip{next} {print}' "$APP" > "$ROOT/Ipsio-log-only.swift"
grep -qF '_ = self.run("open-link", [m.link]) }' "$ROOT/Ipsio-log-only.swift" || fail "the log-only mutant was built" "the openLinkCalendar block changed shape"
open_failed_heard "$ROOT/Ipsio-log-only.swift" && fail "an app that only logs OPEN_FAILED fails the bench" || ok "an app that only logs OPEN_FAILED fails the bench"
grep -qF 'lead: minutes("OPEN_LINK_BEFORE_MIN", 1)' "$APP" && ok "the link opens OPEN_LINK_BEFORE_MIN (1) minute before" || fail "the link opens OPEN_LINK_BEFORE_MIN (1) minute before"
# #6: the extension reads the COMPUTER meter (`silence` of `level`), never the
# microphone's mic_silence, and is asked only when no other meeting is the
# target, so the next meeting always takes over.
grep -qF 'computerSilence = verdict == "MEASURING" ? nil : Int(s.state["silence"] ?? "")' "$APP" && ok "the extension reads the computer track" || fail "the extension reads the computer track"
grep -qF 'if target == nil, let until = Schedule.extend(' "$APP" && ok "the extension never holds off the next meeting" || fail "the extension never holds off the next meeting"
grep -qF 'maxExtend: minutes("CALENDAR_EXTEND_MAX_MIN", 60)' "$APP" && ok "the extension cap comes from CALENDAR_EXTEND_MAX_MIN (60)" || fail "the extension cap comes from CALENDAR_EXTEND_MAX_MIN (60)"
grep -A2 'if alarm && !alarmGiven {' "$APP" | grep -qF 'hookAlarm("silence")' && ok "the silence hook runs once per episode" || fail "the silence hook runs once per episode"
grep -A2 'if micAlarm && !micAlarmGiven {' "$APP" | grep -qF 'hookAlarm("microphone")' && ok "the microphone hook runs once per episode" || fail "the microphone hook runs once per episode"
grep -qF 'DispatchQueue.global().async { _ = self.run("alarm", [reason, f]) }' "$APP" && ok "the alarm hook runs off the main thread" || fail "the alarm hook runs off the main thread"

# ------------------------------------------------------------- app texts ---
# A key repeated in a Swift dictionary literal crashes the app at launch, and a
# key missing in one language shows the raw key on screen.
swkeys() { sed -n "/let $1: \[String: String\] = \[/,/^        \]/p" "$APP" | grep -oE '"[a-z][a-zA-Z0-9_]*": "' | sed -E 's/^"//; s/": "$//'; }
SPT=$(swkeys pt | sort); SEN=$(swkeys en | sort)
same "app texts: no key repeated in pt" "$(printf '%s\n' "$SPT" | uniq -d)" ""
same "app texts: no key repeated in en" "$(printf '%s\n' "$SEN" | uniq -d)" ""
same "app texts: the same keys in pt and en" "$SPT" "$SEN"
[ "$(printf '%s\n' "$SPT" | wc -l)" -gt 80 ] && ok "app text extraction found the dictionaries" || fail "app text extraction found the dictionaries"
# Every setup item and every fix button has its text. The keys come from
# Setup.order itself: a hand-written list here skipped every item added later.
SETUP_KEYS=$(sed -n '/static let order = \[/,/\]/p' "$HERE/../app/Setup.swift" | grep -oE '"[a-z_]+"' | tr -d '"' | sort -u)
[ "$(printf '%s\n' "$SETUP_KEYS" | grep -cxE 'script|calendar|autologin')" -eq 3 ] && ok "setup item extraction read Setup.order" || fail "setup item extraction read Setup.order"
for k in $SETUP_KEYS; do
  printf '%s\n' "$SPT" | grep -qx "setup_$k" && printf '%s\n' "$SPT" | grep -qx "setup_${k}_hint" || fail "setup item '$k' has a title and a hint"
done
ok "every setup item has a title and a hint"
for k in $(grep -oE 'return "fix_[a-z]+"' "$APP" | sed -E 's/return "//; s/"$//'); do
  printf '%s\n' "$SPT" | grep -qx "$k" || fail "fix button '$k' has a text"
done
ok "every fix button has a text"

echo
echo "$((TOTAL-FAILS))/$TOTAL ok"
[ "$FAILS" -eq 0 ]
