#!/bin/bash
# shellcheck disable=SC2154
# (L, DIR and CONF come from ipsio.sh, sourced below.)
# transcribe.sh: optional transcriber for Ipsio recordings (#15). It runs from
# the POST_RECORDING hook, with the saved recording as $1:
#   POST_RECORDING='bash ~/Applications/Ipsio.app/Contents/Resources/transcribe.sh'
# and writes "<recording>.transcript.md" next to it, one section per side.
#
# Per track, never the mix: on the mix two people talking at once become one
# sentence, and the separate tracks are what say who spoke (README, Use):
#   meeting (3 audio tracks): 0:a:1 = the computer (the others), 0:a:2 = the
#     microphone (you); the mix, 0:a:0, is not transcribed;
#   class (1 audio track):    0:a:0 = the computer.
# Each side is taken out with ffmpeg -map 0:a:N -c copy (no re-encoding: the
# engine gets the very samples that were recorded) into a private work folder
# and handed to the engine.
#
# The engine is pluggable: TRANSCRIBE_COMMAND in the conf, run with the track
# file (Matroska audio, .mka) as $1, printing the text on stdout. A Whisper of
# your choice plugs in here (README has an example). Nothing in this script
# sends audio or text anywhere; where the engine runs is the engine's business.
#
# All or nothing: a side whose extraction or engine fails, or whose text is
# empty, leaves the transcript incomplete. Then no .transcript.md is written
# (a transcript with one side would read as if only the others, or only you,
# spoke), the log says which side is missing, and it exits 1. The original is
# only read: it stays read-only, with its hash.
#
# When every side is in, the office panel gets reuniao_transcrita (1), with
# the same ref as the recording's reuniao_gravada (its SHA-256). Only the
# event: the text, the title and the file name never go in the signal (see
# "signal to a panel" in ipsio.sh, whose queue and gates this reuses).
HERE="$(cd "$(dirname "$0")" && pwd)"
# The functions and the conf of ipsio.sh, without running anything.
# shellcheck source=ipsio.sh
IPSIO_ONLY_FUNCTIONS=1 . "${IPSIO_SCRIPT:-$HERE/ipsio.sh}"

F="${1:-}"
say() { echo "$(date '+%F %T') transcribe: $*"; }
[ -n "$F" ] || { echo "usage: transcribe.sh <recording.mkv>"; state verdict=BAD_TRANSCRIBE; exit 1; }
[ -f "$F" ] || { say "no recording at the given path"; state verdict=NO_FILE; exit 1; }
if [ -z "${TRANSCRIBE_COMMAND:-}" ]; then
  say "TRANSCRIBE_COMMAND is not set in $CONF: nothing transcribed"; state verdict=NO_ENGINE; exit 1
fi

# The track layout decides the sides: "track<TAB>key" per side.
n=$(ffprobe -v error -select_streams a -show_entries stream=index -of csv=p=0 "$F" 2>/dev/null | grep -c '[0-9]')
case "$n" in
  1) mode=class; sides=$'0\tcomputer';;
  3) mode=meeting; sides=$'1\tothers\n2\tme';;
  *) say "$n audio track(s): not a layout Ipsio records (1 in class, 3 in meeting)"; state verdict=UNKNOWN_TRACKS tracks="$n"; exit 1;;
esac

[ -d "$DIR" ] || (umask 077; mkdir -p "$DIR")
WORK=$(umask 077; mktemp -d "$DIR/transcribe.XXXXXX") || { say "no work folder in $DIR"; state verdict=NO_WORK_DIR; exit 1; }
trap 'rm -rf "$WORK"' EXIT

# heading <key>: the section title, in the UI language.
heading() {
  if [ "$L" = en ]; then case "$1" in
    others) echo "## The others (computer sound, track 2)";;
    me) echo "## You (microphone, track 3)";;
    computer) echo "## Computer sound (track 1)";;
  esac; else case "$1" in
    others) echo "## Os outros (som do computador, faixa 2)";;
    me) echo "## Você (microfone, faixa 3)";;
    computer) echo "## Som do computador (faixa 1)";;
  esac; fi
}

missing="" done_n=0
while IFS=$'\t' read -r tr key; do
  [ -n "$key" ] || continue
  a="$WORK/track-$tr.mka"; txt="$WORK/$key.txt"
  if ! ffmpeg -nostdin -hide_banner -v error -y -i "$F" -map "0:a:$tr" -c copy "$a" < /dev/null || [ ! -s "$a" ]; then
    say "track $tr ($key): ffmpeg could not take it out"; missing="${missing:+$missing,}$key"; continue
  fi
  bash -c "$TRANSCRIBE_COMMAND \"\$1\"" ipsio-transcribe "$a" < /dev/null > "$txt"
  rc=$?
  if [ "$rc" != 0 ]; then say "track $tr ($key): the engine failed (rc=$rc)"; missing="${missing:+$missing,}$key"; continue; fi
  if ! grep -q '[^[:space:]]' "$txt"; then say "track $tr ($key): the engine returned no text"; missing="${missing:+$missing,}$key"; continue; fi
  say "track $tr ($key): ok"; done_n=$((done_n+1))
done <<< "$sides"

if [ -n "$missing" ]; then
  say "incomplete, missing: $missing; no transcript written"
  state verdict=TRANSCRIPT_INCOMPLETE mode="$mode" missing="$missing" sides="$done_n"
  exit 1
fi

OUT="${F%.*}.transcript.md"
{
  echo "# $(basename "$F")"
  while IFS=$'\t' read -r tr key; do
    [ -n "$key" ] || continue
    echo; heading "$key"; echo; cat "$WORK/$key.txt"
  done <<< "$sides"
} > "$WORK/transcript.md"
(umask 077; cp "$WORK/transcript.md" "$OUT.tmp") && mv -f "$OUT.tmp" "$OUT" || { say "could not write the transcript next to the recording"; state verdict=NOT_WRITTEN; exit 1; }
say "written: $(basename "$OUT") ($done_n side(s))"

sum=$(awk 'NR==1{print $1}' "$F.sha256" 2>/dev/null)
[ -n "$sum" ] || sum=$(sha256_of "$F")
signal_transcribed "$F" "$sum" "$mode" || true
state verdict=TRANSCRIBED mode="$mode" sides="$done_n" file="$OUT"
