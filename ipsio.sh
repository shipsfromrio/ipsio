#!/bin/bash
# ipsio.sh: records the SCREEN + the COMPUTER SOUND (through BlackHole) and,
# in meeting mode, the MICROPHONE too, into a single .mkv.
# Usage: start | level | check | status | stop | test | doctor | alarm | cut |
#        open-link |
#        folder | title | output | device | language | mode | microphone
#
# Every recording rule lives here; the Ipsio app only calls subcommands and
# shows their output. Output speaks in two layers: first line = the verdict in
# words (the app uses it as the popup title), then the explanation, and last a
# technical-detail line with the numbers, because nobody knows what -20 dB is.
# It ends with ONE machine line, "#state key=value ...", identical in every
# language: that line, never the text, is what the app reads to pick icon and
# alarm.
#
# Language: UI_LANGUAGE='pt' or 'en' in the conf (default: the system language).
# Human text is translated; keys, file names and the #state line are not.
#
# Why it is built this way (each line is a measured incident; see README):
# - Shift+Cmd+5 recorded 8h23 / 228 GB with NO audio. macOS cannot capture
#   its own sound without a virtual driver (BlackHole).
# - With BlackHole installed, a whole morning came out SILENT (-91 dB): Zoom
#   picks its own speaker and ignores the system output. The speaker INSIDE
#   Zoom has to be Ipsio's output device. And the verdict measures VOLUME,
#   because "an audio stream exists" was the check that lied that day.
# - The LIVE meter (level subcommand) exists to catch that in 2 minutes, not
#   at lunch: the same ffmpeg that records writes the RMS of every second
#   (astats direct=1), with no second BlackHole reader (a second ffmpeg reading
#   the same device measured -inf while the first one was recording).
# - .mkv, not .mp4: an abrupt cut (battery, kill) leaves the .mkv readable.
# - -nostdin: without it, a background ffmpeg "eats" the script's stdin.
# - avfoundation indexes are found at run time, by EXACT name and in the right
#   section (video or audio), never hardcoded ("4:0" changed from Mac to Mac).
# - caffeinate tied to ffmpeg: a sleeping display records black, and system
#   sleep kills the capture (nearly happened 6h40 into a recording, on battery).
# - screencapture REFUSES a destination whose name starts with a dot and still
#   returns 0: the permission proof is the file existing with a size.
# - A microphone macOS will not open (permission denied, input at zero) does
#   not fail: it delivers DIGITAL silence, -inf. A real microphone has room
#   noise (-60 dB measured with nobody talking, -32 dB with a voice). So
#   "dead" is below -80 dB, not "nobody spoke".

# /opt/homebrew/bin (Apple Silicon) and /usr/local/bin (Intel) go at the END of
# PATH: launchd does not add them, and at the end they do not hide test doubles.
case ":$PATH:" in *:/opt/homebrew/bin:*) ;; *) PATH="$PATH:/opt/homebrew/bin";; esac
case ":$PATH:" in *:/usr/local/bin:*) ;; *) PATH="$PATH:/usr/local/bin";; esac
export PATH

DIR="${IPSIO_DIR:-$HOME/.ipsio}"
PIDFILE="$DIR/pid"
LEVEL="$DIR/level"
LEVEL_MIC="$DIR/level-mic"
LOG="$DIR/log"
FILEREC="$DIR/file"
MODEREC="$DIR/recording-mode"
ORIG_OUTPUT="$DIR/original-output"
# Configuration (the app writes it; editing by hand works too), shell format:
#   RECORDINGS_DIR='/Users/someone/Movies/Ipsio'
#   TITLE='Sample course'
#   MODE='class'                       (class = listen only; meeting = + microphone)
#   MICROPHONE='MacBook Pro Microphone' (empty = the system default input)
#   OUTPUT_DEVICE='Ipsio'
#   MIN_FREE_GB='20'
#   UI_LANGUAGE='pt'
# IPSIO_TITLE and IPSIO_MODE in the environment override the conf for ONE
# recording (that is how the app's calendar records a meeting under its name).
CONF="$DIR/conf"
# shellcheck source=/dev/null
[ -f "$CONF" ] && . "$CONF"
FOLDER="${RECORDINGS_DIR:-$HOME/Movies/Ipsio}"
TITLE=$(printf '%s' "${IPSIO_TITLE:-${TITLE:-}}" | tr '\n\r\t' '   ' | sed -E 's#[/:]#-#g; s/^ +| +$//g')
MODE="${IPSIO_MODE:-${MODE:-class}}"; [ "$MODE" = "meeting" ] || MODE=class
DEVICE="${OUTPUT_DEVICE:-Ipsio}"
MIN_GB="${MIN_FREE_GB:-20}"
MIC="${MICROPHONE:-}"
if [ -z "${UI_LANGUAGE:-}" ]; then
  case "$(defaults read -g AppleLanguages 2>/dev/null | tr -d ' \n"(' | cut -c1-2)" in pt) UI_LANGUAGE=pt;; *) UI_LANGUAGE=en;; esac
fi
L="$UI_LANGUAGE"; [ "$L" = "en" ] || L=pt
# Thresholds, in dB of RMS (10 s average, one sample per second).
METER_STALE_S=20   # live meter without a new sample this long = no sound coming in
SILENCE_DB=-60      # computer sound below this = nobody talking there
MIC_DEAD_DB=-80     # microphone below this = a dead microphone, not silence

# t <key> [args...]: human text in the chosen language. Fixed keys.
t() {
  local k="$1"; shift
  if [ "$L" = "en" ]; then case "$k" in
    already_recording) echo "ALREADY RECORDING"; echo "A recording is in progress. Stop it before starting another.";;
    no_blackhole) echo "NO BLACKHOLE"; echo "The BlackHole audio driver is not among the devices. Run install.sh again or restart the Mac.";;
    no_screen) echo "NO SCREEN TO RECORD"; echo "ffmpeg did not find the screen (Capture screen 0).";;
    no_microphone) echo "NO MICROPHONE"; echo "Meeting mode needs the microphone '$1' and it is not among the devices. Pick another one in the Ipsio menu, or set MICROPHONE in $CONF.";;
    microphone_is_blackhole) echo "THE MICROPHONE IS BLACKHOLE"; echo "The system input is '$1', which is the recorder itself, not your voice. In System Settings > Sound > Input, choose the real microphone.";;
    microphone_dead_start) echo "RECORDING, BUT THE MICROPHONE IS DEAD"; echo "Screen and computer sound are being recorded to $1, but the microphone '$2' delivers digital silence: the macOS Microphone permission is missing, or the input volume is at zero. The others are being recorded; your voice is not.";;
    missing_device) echo "MISSING DEVICE $DEVICE"; echo "Create the multi-output device '$DEVICE' (run install.sh again, or Audio MIDI Setup).";;
    folder_inaccessible) echo "FOLDER NOT ACCESSIBLE"; echo "Could not create the folder $FOLDER";;
    invalid_dir) echo "INVALID STATE FOLDER"; echo "The folder $DIR has a character the recorder cannot use in its paths (space, colon, comma, quote, bracket). Point IPSIO_DIR to a simple path.";;
    disk_full) echo "DISK FULL"; echo "Only $1 GB free in $FOLDER, and a recording takes about 2 GB per hour. Free some space (configured minimum: ${MIN_GB} GB).";;
    no_permission) echo "NO SCREEN RECORDING PERMISSION"; echo "macOS does not let this program record the screen. In System Settings > Privacy & Security > Screen & System Audio Recording, enable Ipsio (or Terminal) and reopen it.";;
    battery_warning) echo "WARNING: the Mac is on BATTERY. An 8-hour recording will not fit; plug it in.";;
    did_not_start) echo "DID NOT START"; echo "The recorder died on startup. Last lines of the log:";;
    recording) echo "RECORDING"; echo "Screen and sound are being recorded to $1. In Zoom, Teams or Meet, keep Speaker = $DEVICE. Sound is checked automatically every second.";;
    recording_meeting) echo "RECORDING THE MEETING"; echo "Screen, the others and your voice (microphone '$2') are being recorded to $1. In Zoom, Teams or Meet, keep Speaker = $DEVICE.";;
    no_sound) echo "NO SOUND"; echo "The screen is recording, but NO sound is coming in. In Zoom, Teams or Meet, go to Audio and set Speaker = $DEVICE. Then check again.";;
    sound_low) echo "SOUND TOO LOW"; echo "There is sound, but weak. Raise the volume inside Zoom or Teams (not the keyboard) and check again.";;
    sound_loud) echo "SOUND TOO LOUD"; echo "It is coming in too loud and may distort. Lower the volume a bit inside Zoom or Teams.";;
    sound_ok) echo "SOUND OK"; echo "Screen and sound are coming in. Keep recording.";;
    microphone_dead) echo "Microphone dead for about $1 s (permission, mute or input volume at zero).";;
    not_recording) echo "NOT RECORDING"; echo "There is no recording in progress.";;
    measuring) echo "MEASURING"; echo "First seconds; sound is measured every second.";;
    silent_for) echo "Silent for about $1 s.";;
    meter_stalled) echo "NO SOUND"; echo "The recorder has received no sound for about $1 s: the sound device may have been unplugged or taken by another app. Stop and record again; if it repeats, restart the Mac.";;
    no_track) echo "NO SOUND"; echo "The file has no audio track. Stop, check that BlackHole is among the devices, and record again.";;
    too_early) echo "TOO EARLY"; echo "Could not measure yet. Wait 1 minute of speech and check again.";;
    does_not_open) echo "FILE DOES NOT OPEN"; echo "$1 ended up with $2 but ffprobe cannot read its duration. Do not delete it: .mkv is usually recoverable (ffmpeg -i file -c copy new.mkv).";;
    saved) echo "RECORDING SAVED";;
    saved_silent) echo "RECORDING SAVED, BUT SILENT";;
    saved_gaps) echo "RECORDING SAVED, WITH SOUND GAPS";;
    saved_mic_dead) echo "RECORDING SAVED, BUT YOUR MICROPHONE WAS DEAD";;
    saved_body) echo "$1: $2, $3, $4. It is in $5.";;
    mic_sum_dead) printf "microphone DEAD %d%% of the time" "$1";;
    mic_sum_ok) echo "microphone OK";;
    was_not_recording) echo "NOT RECORDING"; echo "There was no recording in progress.";;
    test_no_video) echo "TEST FAILED: NO VIDEO"; echo "The file has no image. Check the Screen Recording permission.";;
    test_no_sound) echo "TEST FAILED: NO SOUND"; echo "The test sentence did not make it into the recording. Check that the Mac has sound and that the device $DEVICE exists.";;
    test_no_microphone) echo "TEST FAILED: MICROPHONE DEAD"; echo "Computer sound made it into the recording, but the microphone '$1' delivered digital silence. Check the Microphone permission (System Settings > Privacy & Security > Microphone) and the input volume.";;
    test_ok) echo "TEST OK"; echo "Screen and sound made it into the test recording. The test file was deleted. On the day, check Speaker in Zoom, Teams or Meet = $DEVICE.";;
    test_ok_meeting) echo "TEST OK (MEETING)"; echo "Screen, computer sound and the microphone '$1' made it into the test recording. The test file was deleted.";;
    detail) echo "technical detail: $*";;
    detail_start) echo "pid $1, system output $2, $3 GB free, caffeinate on, mode $4";;
    detail_level) echo "level now $1 dB, $2 recorded, $3, disk for another $4 GB (~$5 h)";;
    detail_mic) echo "microphone now $1 dB";;
    detail_check) echo "whole-file average $1 dB, peak $2 dB, $3 recorded, $4";;
    detail_stop) echo "Mac sound back to $1";;
    detail_test) echo "average $1 dB in the 10 s test";;
    detail_test_mic) echo "average $1 dB in the 10 s test, microphone $2 dB";;
    recorded) echo "$1 recorded, $2";;
    stopped) echo "stopped (nothing recording)";;
    sum_silent) printf "NO SOUND %d%% of the time (SILENT)" "$1";;
    sum_gaps) printf "sound only %d%% of the time (average %.0f dB)" "$1" "$2";;
    sum_low) printf "sound LOW (average %.0f dB)" "$1";;
    sum_ok) printf "sound OK (average %.0f dB, silence %d%% of the time)" "$1" "$2";;
    no_measure) echo "no measurement";;
    no_ffmpeg) echo "NO FFMPEG"; echo "ffmpeg is not installed. Run install.sh, or: brew install ffmpeg";;
    no_switchaudio) echo "NO SWITCHAUDIOSOURCE"; echo "SwitchAudioSource is not installed. Run install.sh, or: brew install switchaudio-osx";;
    doctor_ok) echo "SETUP COMPLETE"; echo "Everything Ipsio needs is in place.";;
    doctor_incomplete) echo "SETUP INCOMPLETE"; echo "Fix the items marked with X, then check again.";;
    doctor_item) echo "OK  $1";;
    doctor_calendar_none) echo "--  calendar: none connected (optional; menu > Connect calendar)";;
    doctor_calendar) echo "OK  calendar: $1";;
    doctor_no_autologin) echo "!   automatic login is off: after a restart (update, power cut) the Mac waits at the login window and nothing records until someone logs in. System Settings > Users & Groups > Automatically log in as (needs FileVault off).";;
    doctor_other_recorder) echo "!   another recorder is running (pid $1): two programs reading BlackHole at once can leave one of them silent. Stop it before Ipsio records.";;
    cut_usage) echo "usage: ipsio.sh cut <recording> ['YYYY-MM-DD HH:MM HH:MM Name' ...]   (no meetings: $DIR/calendar.txt; '-': read them from stdin)";;
    cut_no_file) echo "FILE NOT FOUND"; echo "There is no recording at $1.";;
    cut_no_start) echo "START UNKNOWN"; echo "$1 has no .start next to it and its name does not begin with YYYY-MM-DD_HH-MM: without the wall-clock start the cut would land on the wrong second.";;
    cut_bad_entry) echo "MEETING NOT UNDERSTOOD"; echo "This line is not 'YYYY-MM-DD HH:MM HH:MM Name': $1. Nothing was cut.";;
    cut_nothing) echo "NOTHING TO CUT"; echo "Fewer than two of the meetings given fall inside $1 ($2 found), so it stays one file.";;
    cut_failed) echo "CUT FAILED"; echo "ffmpeg could not write $1. The pieces of this run were removed; the original is untouched.";;
    cut_done) echo "CUT INTO $1 FILES"; echo "One file per meeting, next to the original, copied without re-encoding, each with its .sha256 and .start. The original is untouched.";;
    cut_piece) echo "  $1  (from $2${3:+ to $3} of the original)";;
    detail_cut) echo "cut at $1 s; start taken from the $2";;
    open_link_usage) echo "usage: ipsio.sh open-link <meeting link>";;
    open_link_off) echo "OPENING LINKS IS OFF"; echo "Nothing was opened. Set OPEN_LINK='1' in $CONF to open each calendar meeting a minute before it starts.";;
    open_link_bad) echo "NOT A MEETING LINK"; echo "Only Meet, Zoom, Teams and Webex links are opened. Nothing was opened or closed.";;
    open_link_done) echo "MEETING OPENED"; echo "The link was opened in a new $OPEN_BROWSER window; $1 old meeting tab(s) were closed first.";;
    open_link_already) echo "MEETING ALREADY OPEN"; echo "This meeting is already open in $OPEN_BROWSER: it was left as it was. $1 other meeting tab(s) were closed.";;
    open_link_failed) echo "COULD NOT OPEN THE MEETING"; echo "$OPEN_BROWSER did not open the link. Open it by hand.";;
  esac; else case "$k" in
    already_recording) echo "JÁ ESTÁ GRAVANDO"; echo "Há uma gravação em andamento. Pare antes de começar outra.";;
    no_blackhole) echo "SEM BLACKHOLE"; echo "O driver de áudio BlackHole não aparece nos dispositivos. Rode o install.sh de novo ou reinicie o Mac.";;
    no_screen) echo "SEM TELA PARA GRAVAR"; echo "O ffmpeg não encontrou a tela (Capture screen 0).";;
    no_microphone) echo "SEM MICROFONE"; echo "O modo reunião precisa do microfone '$1' e ele não aparece nos dispositivos. Escolha outro no menu do Ipsio, ou ajuste MICROPHONE em $CONF.";;
    microphone_is_blackhole) echo "O MICROFONE É O BLACKHOLE"; echo "A entrada do sistema é '$1', que é o próprio gravador, não a sua voz. Em Ajustes do Sistema > Som > Entrada, escolha o microfone de verdade.";;
    microphone_dead_start) echo "GRAVANDO, MAS O MICROFONE ESTÁ MUDO"; echo "Tela e som do computador estão sendo gravados em $1, mas o microfone '$2' entrega silêncio digital: falta a permissão de Microfone do macOS, ou o volume de entrada está no zero. Os outros estão sendo gravados; a sua voz não.";;
    missing_device) echo "FALTA O DISPOSITIVO $DEVICE"; echo "Crie o dispositivo de saída múltipla '$DEVICE' (rode o install.sh de novo, ou Configuração de Áudio e MIDI).";;
    folder_inaccessible) echo "PASTA INACESSÍVEL"; echo "Não consegui criar a pasta $FOLDER";;
    invalid_dir) echo "PASTA DE ESTADO INVÁLIDA"; echo "A pasta $DIR tem um caractere que o gravador não aceita nos caminhos (espaço, dois-pontos, vírgula, aspas, colchete). Aponte IPSIO_DIR para um caminho simples.";;
    disk_full) echo "DISCO CHEIO"; echo "Só há $1 GB livres em $FOLDER, e uma gravação gasta cerca de 2 GB por hora. Libere espaço (mínimo configurado: ${MIN_GB} GB).";;
    no_permission) echo "SEM PERMISSÃO DE TELA"; echo "O macOS não deixa este programa gravar a tela. Em Ajustes do Sistema > Privacidade e Segurança > Gravação de Tela e Áudio do Sistema, ligue o Ipsio (ou o Terminal) e reabra.";;
    battery_warning) echo "AVISO: o Mac está na BATERIA. Uma gravação de 8 h não cabe; ligue na tomada.";;
    did_not_start) echo "NÃO COMEÇOU"; echo "O gravador morreu ao iniciar. Últimas linhas do log:";;
    recording) echo "GRAVANDO"; echo "Tela e som sendo gravados em $1. No Zoom, Teams ou Meet, deixe o alto-falante = $DEVICE. O som é conferido sozinho a cada segundo.";;
    recording_meeting) echo "GRAVANDO A REUNIÃO"; echo "Tela, os outros e a sua voz (microfone '$2') sendo gravados em $1. No Zoom, Teams ou Meet, deixe o alto-falante = $DEVICE.";;
    no_sound) echo "SEM SOM"; echo "A tela está gravando, mas o som NÃO está entrando. No Zoom, Teams ou Meet, vá em Áudio e escolha alto-falante = $DEVICE. Depois confira de novo.";;
    sound_low) echo "SOM BAIXO"; echo "Tem som, mas fraco. Suba o volume dentro do Zoom ou Teams (não o do teclado) e confira de novo.";;
    sound_loud) echo "SOM ALTO"; echo "Está entrando alto demais e pode distorcer. Abaixe um pouco o volume dentro do Zoom ou Teams.";;
    sound_ok) echo "SOM OK"; echo "Tela e som estão entrando. Pode deixar gravando.";;
    microphone_dead) echo "Microfone mudo há cerca de $1 s (permissão, mudo ou volume de entrada no zero).";;
    not_recording) echo "NADA GRAVANDO"; echo "Não há gravação em andamento.";;
    measuring) echo "MEDINDO"; echo "Primeiros segundos; o som é medido a cada segundo.";;
    silent_for) echo "Silêncio há cerca de $1 s.";;
    meter_stalled) echo "SEM SOM"; echo "O gravador não recebe som há cerca de $1 s: o dispositivo de som pode ter sido desconectado ou tomado por outro app. Pare e grave de novo; se repetir, reinicie o Mac.";;
    no_track) echo "SEM SOM"; echo "O arquivo não tem faixa de áudio. Pare, confira se o BlackHole aparece nos dispositivos e grave de novo.";;
    too_early) echo "AINDA CEDO"; echo "Ainda não deu para medir. Espere 1 minuto de fala e confira de novo.";;
    does_not_open) echo "ARQUIVO NÃO ABRE"; echo "$1 ficou com $2 mas o ffprobe não lê a duração. Não apague: o .mkv costuma ser recuperável (ffmpeg -i arquivo -c copy novo.mkv).";;
    saved) echo "GRAVAÇÃO SALVA";;
    saved_silent) echo "GRAVAÇÃO SALVA, MAS MUDA";;
    saved_gaps) echo "GRAVAÇÃO SALVA, COM FALHAS DE SOM";;
    saved_mic_dead) echo "GRAVAÇÃO SALVA, MAS O SEU MICROFONE FICOU MUDO";;
    saved_body) echo "$1: $2, $3, $4. Está em $5.";;
    mic_sum_dead) printf "microfone MUDO em %d%% do tempo" "$1";;
    mic_sum_ok) echo "microfone OK";;
    was_not_recording) echo "NADA GRAVANDO"; echo "Não havia gravação em andamento.";;
    test_no_video) echo "TESTE FALHOU: SEM VÍDEO"; echo "O arquivo saiu sem imagem. Confira a permissão de Gravação de Tela.";;
    test_no_sound) echo "TESTE FALHOU: SEM SOM"; echo "A frase de teste não entrou na gravação. Confira se o Mac está com som e se o dispositivo $DEVICE existe.";;
    test_no_microphone) echo "TESTE FALHOU: MICROFONE MUDO"; echo "O som do computador entrou na gravação, mas o microfone '$1' entregou silêncio digital. Confira a permissão de Microfone (Ajustes do Sistema > Privacidade e Segurança > Microfone) e o volume de entrada.";;
    test_ok) echo "TESTE OK"; echo "Tela e som entraram na gravação de teste. O arquivo de teste foi apagado. No dia, confira o alto-falante do Zoom, Teams ou Meet = $DEVICE.";;
    test_ok_meeting) echo "TESTE OK (REUNIÃO)"; echo "Tela, som do computador e o microfone '$1' entraram na gravação de teste. O arquivo de teste foi apagado.";;
    detail) echo "detalhe técnico: $*";;
    detail_start) echo "pid $1, saída do sistema $2, $3 GB livres, caffeinate ativo, modo $4";;
    detail_level) echo "nível agora $1 dB, $2 gravados, $3, disco para mais $4 GB (~$5 h)";;
    detail_mic) echo "microfone agora $1 dB";;
    detail_check) echo "média do arquivo inteiro $1 dB, pico $2 dB, $3 gravados, $4";;
    detail_stop) echo "som do Mac de volta para $1";;
    detail_test) echo "média $1 dB no teste de 10 s";;
    detail_test_mic) echo "média $1 dB no teste de 10 s, microfone $2 dB";;
    recorded) echo "gravados $1, $2";;
    stopped) echo "parado (nada gravando)";;
    sum_silent) printf "SEM SOM em %d%% do tempo (MUDA)" "$1";;
    sum_gaps) printf "som em só %d%% do tempo (média %.0f dB)" "$1" "$2";;
    sum_low) printf "som BAIXO (média %.0f dB)" "$1";;
    sum_ok) printf "som OK (média %.0f dB, silêncio em %d%% do tempo)" "$1" "$2";;
    no_measure) echo "sem medida";;
    no_ffmpeg) echo "SEM FFMPEG"; echo "O ffmpeg não está instalado. Rode o install.sh, ou: brew install ffmpeg";;
    no_switchaudio) echo "SEM SWITCHAUDIOSOURCE"; echo "O SwitchAudioSource não está instalado. Rode o install.sh, ou: brew install switchaudio-osx";;
    doctor_ok) echo "INSTALAÇÃO COMPLETA"; echo "Tudo de que o Ipsio precisa está no lugar.";;
    doctor_incomplete) echo "INSTALAÇÃO INCOMPLETA"; echo "Resolva os itens marcados com X e confira de novo.";;
    doctor_item) echo "OK  $1";;
    doctor_calendar_none) echo "--  agenda: nenhuma conectada (opcional; menu > Conectar agenda)";;
    doctor_calendar) echo "OK  agenda: $1";;
    doctor_no_autologin) echo "!   o login automático está desligado: depois de um reinício (atualização, queda de energia) o Mac para na tela de login e nada grava até alguém entrar. Ajustes do Sistema > Usuários e Grupos > Iniciar sessão automaticamente como (exige o FileVault desligado).";;
    doctor_other_recorder) echo "!   outro gravador está rodando (pid $1): dois programas lendo o BlackHole ao mesmo tempo podem deixar um deles mudo. Pare-o antes de o Ipsio gravar.";;
    cut_usage) echo "uso: ipsio.sh cut <gravação> ['AAAA-MM-DD HH:MM HH:MM Nome' ...]   (sem reuniões: $DIR/calendar.txt; '-': lê da entrada padrão)";;
    cut_no_file) echo "ARQUIVO NÃO ENCONTRADO"; echo "Não há gravação em $1.";;
    cut_no_start) echo "INÍCIO DESCONHECIDO"; echo "$1 não tem um .start ao lado e o nome não começa com AAAA-MM-DD_HH-MM: sem o início no relógio o corte cairia no segundo errado.";;
    cut_bad_entry) echo "REUNIÃO NÃO ENTENDIDA"; echo "Esta linha não está no formato 'AAAA-MM-DD HH:MM HH:MM Nome': $1. Nada foi cortado.";;
    cut_nothing) echo "NADA A CORTAR"; echo "Menos de duas das reuniões informadas caem dentro de $1 (achei $2), então ele fica um arquivo só.";;
    cut_failed) echo "O CORTE FALHOU"; echo "O ffmpeg não conseguiu escrever $1. Os pedaços desta rodada foram apagados; o original está intacto.";;
    cut_done) echo "CORTADO EM $1 ARQUIVOS"; echo "Um arquivo por reunião, ao lado do original, copiados sem recodificar, cada um com o seu .sha256 e .start. O original está intacto.";;
    cut_piece) echo "  $1  (de $2${3:+ até $3} do original)";;
    detail_cut) echo "cortes em $1 s; início tirado do $2";;
    open_link_usage) echo "uso: ipsio.sh open-link <link da reunião>";;
    open_link_off) echo "ABRIR O LINK ESTÁ DESLIGADO"; echo "Nada foi aberto. Ponha OPEN_LINK='1' em $CONF para abrir cada reunião da agenda um minuto antes do início.";;
    open_link_bad) echo "NÃO É LINK DE REUNIÃO"; echo "Só links do Meet, Zoom, Teams e Webex são abertos. Nada foi aberto nem fechado.";;
    open_link_done) echo "REUNIÃO ABERTA"; echo "O link foi aberto numa janela nova do $OPEN_BROWSER; antes, $1 aba(s) de reunião antiga(s) foram fechadas.";;
    open_link_already) echo "A REUNIÃO JÁ ESTÁ ABERTA"; echo "Esta reunião já está aberta no $OPEN_BROWSER: ficou como estava. $1 outra(s) aba(s) de reunião foram fechadas.";;
    open_link_failed) echo "NÃO CONSEGUI ABRIR A REUNIÃO"; echo "O $OPEN_BROWSER não abriu o link. Abra à mão.";;
  esac; fi
}

# index video|audio <exact name>: the device's avfoundation index, or nothing.
# Searches only the requested section and by the whole name: by substring an
# "iPhone Microphone" would match "Microphone", and a camera the mic's name.
index() {
  ffmpeg -nostdin -hide_banner -f avfoundation -list_devices true -i "" 2>&1 | awk -v sec="$1" -v name="$2" '
    /AVFoundation video devices/ { s = "video"; next }
    /AVFoundation audio devices/ { s = "audio"; next }
    s == sec && match($0, /\[[0-9]+\] /) {
      i = substr($0, RSTART + 1); n = i
      sub(/\].*/, "", i); sub(/^[0-9]+\] /, "", n); sub(/[ \r]+$/, "", n)
      sub(/ +\[uid:[^]]*\]$/, "", n)   # ffmpeg 9 appends the uid
      if (n == name) { print i; exit }
    }'
}
# microphone: the name meeting mode will open. The conf one, or the system
# default input (whoever switches headsets switches the input in Settings).
microphone() { if [ -n "$MIC" ]; then printf '%s\n' "$MIC"; else SwitchAudioSource -c -t input 2>/dev/null; fi; }
# output_to_restore: where the sound goes back to. The output in use before
# start; if it is gone, or was Ipsio's own device, the first real output.
output_to_restore() {
  local o; o=$(cat "$ORIG_OUTPUT" 2>/dev/null)
  if [ -z "$o" ] || [ "$o" = "$DEVICE" ] || ! SwitchAudioSource -a -t output | grep -qxF "$o"; then
    o=$(SwitchAudioSource -a -t output | grep -vxF "$DEVICE" | grep -v '^BlackHole' | head -1)
  fi
  printf '%s\n' "$o"
}
# is_recorder <pid>: alive AND an ffmpeg. After a power cut the pid file
# survives, and its number may be reused by any other process: "alive" alone
# would refuse every start and make stop kill a stranger.
is_recorder() { kill -0 "$1" 2>/dev/null && ps -p "$1" -o args= 2>/dev/null | grep -q ffmpeg; }
recording() { [ -f "$PIDFILE" ] && is_recorder "$(cat "$PIDFILE")"; }
current_file() { cat "$FILEREC" 2>/dev/null; }
recording_mode() { cat "$MODEREC" 2>/dev/null || echo class; }
elapsed() { tr '\r' '\n' < "$LOG" 2>/dev/null | grep -oE 'time=[0-9:]+' | tail -1 | cut -d= -f2 | cut -d. -f1; }
size_of() { [ -f "$1" ] && du -h "$1" | cut -f1 | tr -d ' '; }
free_gb() { df -g "$FOLDER" 2>/dev/null | awk 'NR==2{print $4}'; }
# state <key=value...>: the machine line that ends every output the app reads.
state() { echo "#state $*"; }
# samples <meter file>: one RMS value per line (dB or -inf).
samples() { grep RMS_level "$1" 2>/dev/null | cut -d= -f2; }
last_sample() { samples "$1" | tail -1; }
# file_age <file>: seconds since it was last written (GNU stat, then BSD).
file_age() { local m; m=$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null) || return 1; [ -n "$m" ] || return 1; echo $(( $(date +%s) - m )); }
# trailing_silence <file> <threshold>: consecutive seconds below it at the end.
trailing_silence() { samples "$1" | awk -v lim="$2" '{ if ($1=="-inf" || $1+0 < lim) n++; else n=0 } END{print n+0}'; }
# mic_dead <file>: true if there are samples and ALL are below the dead-mic threshold.
mic_dead() { samples "$1" | awk -v lim="$MIC_DEAD_DB" '{ n++; if (!($1=="-inf" || $1+0 < lim)) alive=1 } END{ exit !(n>0 && !alive) }'; }
# classify <average dB or -inf>: prints the key (NO_SOUND|LOW|LOUD|OK).
# Thresholds: clear speech averages between -30 and -10 dB. Decided by the
# AVERAGE, not the peak: a single click hits 0 dB with the average at -20.
classify() {
  local x="$1"
  if [ "$x" = "-inf" ] || [ -z "$x" ] || awk "BEGIN{exit !($x < $SILENCE_DB)}"; then echo NO_SOUND
  elif awk "BEGIN{exit !($x < -35)}"; then echo LOW
  elif awk "BEGIN{exit !($x > -10)}"; then echo LOUD
  else echo OK; fi
}
verdict() {
  case "$(classify "$1")" in
    NO_SOUND) t no_sound; return 2;;
    LOW) t sound_low;;
    LOUD) t sound_loud;;
    OK) t sound_ok;;
  esac; return 0
}
# sound_summary <meter file>: "CLASS SILENCE_PCT AVERAGE" of the whole
# recording, in zero seconds (one sample per second is already on disk;
# re-reading 8 h of file with volumedetect would take ~1 min with the app stuck).
# 40%: a lunch break recorded along (13% on a real day) must not become
# "gaps"; 40% of silence is already a sign of the wrong speaker.
sound_summary() {
  samples "$1" | awk -v lim="$SILENCE_DB" '
    { n++; if ($1=="-inf" || $1+0 < lim) s++; else { sum+=$1; c++ } }
    END { if (n==0) { print "NO_MEASURE 0 -99"; exit }
          pct = int(100*s/n); avg = (c>0) ? sum/c : -99
          if (pct >= 90) cl="SILENT"; else if (pct >= 40) cl="GAPS"; else if (avg < -35) cl="LOW"; else cl="OK"
          printf "%s %d %.1f\n", cl, pct, avg }'
}
# mic_summary <mic meter file>: "CLASS DEAD_PCT" (DEAD at 90% or more of the
# time; NO_MEASURE without samples).
mic_summary() {
  samples "$1" | awk -v lim="$MIC_DEAD_DB" '
    { n++; if ($1=="-inf" || $1+0 < lim) s++ }
    END { if (n==0) { print "NO_MEASURE 0"; exit }
          pct = int(100*s/n); printf "%s %d\n", (pct >= 90 ? "DEAD" : "OK"), pct }'
}
# track_mean <file> <audio track n>: volumedetect's mean_volume.
track_mean() {
  ffmpeg -nostdin -hide_banner -nostats -i "$1" -map "0:a:$2" -af volumedetect -f null - 2>&1 \
    | grep -oE 'mean_volume: *-?[0-9.inf]+' | grep -oE -- '-?([0-9.]+|inf)$'
}
# safe_path <path>: the path goes into the ffmpeg filter (file=...), where a
# space, colon, comma, quote or bracket changes its meaning.
safe_path() { case "$1" in *[\ :,\;\'\"\[\]\\]*) return 1;; esac; return 0; }
# restore_output: the system output goes back to where it was.
# after_save <file>: once a recording is saved, in the background, its SHA-256
# next to it (<file>.sha256, "shasum -c" format: evidence that the file was not
# changed afterwards) and then the POST_RECORDING hook from the conf, with the
# file as $1 (transcription and the like plug in here). Between the two, the
# signal to the office panel (below), when configured: it reuses the hash and
# goes before the hook, so a slow transcriber does not delay it. $2 is the
# duration in seconds and $3 the recording mode. Every descriptor goes
# to the log: the app reads stop's output to the end, and a child holding that
# pipe would freeze it for as long as the hash or the hook runs. A failing
# hook never touches the video.
sha256_of() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1"; else sha256sum "$1"; fi 2>/dev/null | awk '{print $1}'; }
after_save() {
  local f="$1"
  # The 10 s take of "test" is deleted right after: no evidence, no hook.
  [ "${IPSIO_TEST_TAKE:-}" = 1 ] && return 0
  (
    sum=$(sha256_of "$f")
    if [ -n "$sum" ]; then printf '%s  %s\n' "$sum" "$(basename "$f")" > "$f.sha256.tmp" && mv -f "$f.sha256.tmp" "$f.sha256"; fi
    # The original is evidence (R7): once hashed, it, its hash and its start
    # time become read-only, so nothing trims or re-muxes it in place; tools,
    # the hook included, work on copies. The Trash still takes it.
    [ -n "$sum" ] && chmod a-w "$f" "$f.sha256" 2>/dev/null
    [ -e "$f.start" ] && chmod a-w "$f.start" 2>/dev/null
    # A failing signal never touches the video nor stops the hook.
    signal_recording "$f" "$sum" "${2:-}" "${3:-class}" || true
    if [ -n "${POST_RECORDING:-}" ]; then
      echo "$(date '+%F %T') POST_RECORDING $f"
      bash -c "$POST_RECORDING \"\$1\"" ipsio-hook "$f"
      rc=$?   # before the $(date) below, which resets $?
      echo "$(date '+%F %T') POST_RECORDING rc=$rc"
    fi
  ) < /dev/null >> "$DIR/post-recording.log" 2>&1 &
}
# on_alarm <reason> [file]: the ON_ALARM hook from the conf. The app calls
# "ipsio.sh alarm <reason> <file>" once per alarm episode: silence (no computer
# sound for 90 s), microphone (a dead microphone for 90 s), died (the
# recorder stopped by itself), not_started (a calendar meeting did not start
# recording: permission missing or the start refused), missed (a calendar
# meeting passed while the app was not running, #3), preflight (15 minutes
# before a calendar meeting, a check found what would refuse or cut it, #9) or
# open_failed (with OPEN_LINK=1, open-link could not open the meeting's link,
# #18). For the last four there is no file: $2 is the meeting start, 2026-10-07_08-58, the form recording
# names begin with. The hook gets the reason as $1 and the
# recording, when known, as $2 (a phone notification or a page plugs in here:
# nobody may be at the Mac to see the yellow icon). Same rules as
# POST_RECORDING: in the background, every descriptor to $DIR/alarm.log with the
# exit code, and a failing hook changes nothing. No ON_ALARM, nothing runs.
on_alarm() {
  [ -n "${ON_ALARM:-}" ] || return 0
  (
    echo "$(date '+%F %T') ON_ALARM $1"
    bash -c "$ON_ALARM \"\$1\" \"\$2\"" ipsio-alarm "$1" "${2:-}"
    rc=$?   # before the $(date) below, which resets $?
    echo "$(date '+%F %T') ON_ALARM rc=$rc"
  ) < /dev/null >> "$DIR/alarm.log" 2>&1 &
}

# ---------------------------------------------------- signal to a panel ---
# Optional: after each saved recording, one line per measure goes to the
# panel of the office that runs Ipsio (POST <PROJETOS_SINAL_URL>/projetos/sinal,
# header X-Projetos-Secret). Three measures, tipo=operacao:
#   reuniao_gravada    = 1 per saved recording;
#   minutos_gravados   = its length in minutes (from the ffprobe that stop ran);
#   reuniao_transcrita = 1 when transcribe.sh (the optional POST_RECORDING
#                        transcriber, #15) got the text of every side. Only the
#                        event: the transcript has no field here and never leaves.
#
# What never leaves: the file name, the title, the folder. The title carries
# the meeting name, and a meeting name may carry a person's name. The only
# reference is the recording's SHA-256 (the same one in the .sha256 file),
# written in groups of 8 joined by ':' (ab12cd34:ef56...; remove the ':' to
# get the hex back). Why grouped: the panel refuses a ref with a run of exactly
# 11 or 14 digits (it reads as a CPF/CNPJ), and plain hex has such a run in
# 5.5% of hashes (200,000 random hashes, 11/10/2026): one recording in 18 would
# be refused and lost. A ':' every 8 characters caps any run at 8 digits. The
# same form is used by the house's other reporters.
#
# Optional case link, meta.caso_hash: only when the recording name has a CNJ
# lawsuit number (NNNNNNN-DD.AAAA.J.TR.OOOO) AND PROJETOS_SINAL_SAL is set:
# sha256(salt + the 20 digits), grouped the same way. The number itself never
# leaves; the panel finds the case by hashing its own list with the same salt.
# No salt, no caso_hash (an unsalted hash of a 20-digit number is reversible).
#
# Queue first, send later: every signal goes to $DIR/signals.jsonl, then the
# queue is drained. 200 leaves the queue, 400 (refused) is dropped, anything
# else (403, 409, 5xx, no network) stays for the next drain (`ipsio signals`,
# or the next recording). Each line carries a stable "idempotencia" (ref +
# metric): sent twice, the panel keeps one. Without PROJETOS_SINAL_URL and
# PROJETOS_SINAL_SECRET (conf or environment) nothing is sent and the queue
# just grows; PROJETOS_SINAL_DESLIGADO=1 neither queues nor sends. Every send,
# refusal and drop goes to $DIR/signals.log, never with the secret, the URL's
# answer body, or a file name. The secret goes to curl on stdin (-K -), never
# on its command line, where ps would show it.
SIGNAL_Q="$DIR/signals.jsonl"
SIGNAL_LOG="$DIR/signals.log"
SIGNAL_LOCK="$DIR/signals.lock"
signal_log() { echo "$(date '+%F %T') $*" >> "$SIGNAL_LOG"; }
# grouped <hex>: the hex digest in groups of 8 joined by ':'.
grouped() { printf '%s' "$1" | sed -E 's/(.{8})/\1:/g; s/:$//'; }
# looks_like_document <text>: 0 when the text has a run of 11 or 14 digits
# (with . - / or space inside), the same rule the panel refuses by.
looks_like_document() {
  printf '%s\n' "$1" | awk '{ s = $0
    while (match(s, /[0-9][0-9.\/ -]*[0-9]/)) {
      r = substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH)
      d = r; gsub(/[^0-9]/, "", d)
      if (length(r) >= 11 && (length(d) == 11 || length(d) == 14)) found = 1
    }
  } END { exit !found }'
}
# cnj_in <name>: the 20 digits of the first CNJ number in a name, or nothing.
cnj_in() { printf '%s' "$1" | grep -oE '[0-9]{7}-[0-9]{2}\.[0-9]{4}\.[0-9]\.[0-9]{2}\.[0-9]{4}' | head -1 | tr -cd '0-9'; }
signal_lock() {
  # A lock left by a killed process is stale after 10 minutes.
  [ -d "$SIGNAL_LOCK" ] && [ -n "$(find "$SIGNAL_LOCK" -maxdepth 0 -mmin +10 2>/dev/null)" ] && rmdir "$SIGNAL_LOCK" 2>/dev/null
  for _ in $(seq 1 120); do mkdir "$SIGNAL_LOCK" 2>/dev/null && return 0; sleep 0.5; done
  return 1
}
signal_unlock() { rmdir "$SIGNAL_LOCK" 2>/dev/null; }
# signal_enqueue <hex sha> <metric> <value> <alvo> <meta json> <file name>:
# one line in the queue, unless one with the same idempotencia
# (ipsio:<metric>:<sha>, unique across every project in the panel) is there. The
# line is refused (and logged by rule, never by value) if a field looks like a
# CPF/CNPJ or if the file name shows up anywhere in it.
signal_enqueue() {
  local ref key line when
  ref=$(grouped "$1"); key="ipsio:$2:$1"
  when=$(date '+%Y-%m-%dT%H:%M:%S%z' | sed -E 's/([+-][0-9]{2})([0-9]{2})$/\1:\2/')
  line=$(printf '{"projeto":"ipsio","tipo":"operacao","alvo":"%s","metrica":"%s","valor":%s,"ref":"%s","meta":%s,"ocorrido_em":"%s","idempotencia":"%s"}' \
    "$4" "$2" "$3" "$ref" "$5" "$when" "$key")
  if looks_like_document "$4"; then signal_log "refused $2: pii_alvo"; return 1; fi
  if looks_like_document "$ref"; then signal_log "refused $2: pii_ref"; return 1; fi
  if looks_like_document "$5"; then signal_log "refused $2: pii_meta"; return 1; fi
  case "$line" in *"$6"*) signal_log "refused $2: file name in the signal"; return 1;; esac
  signal_lock || { signal_log "not queued $2: queue locked"; return 1; }
  if [ -f "$SIGNAL_Q" ] && grep -qF "\"idempotencia\":\"$key\"" "$SIGNAL_Q"; then
    signal_log "already queued $2"
  else
    (umask 077; printf '%s\n' "$line" >> "$SIGNAL_Q"); signal_log "queued $2"
  fi
  signal_unlock
}
# signal_recording <file> <hex sha> <duration in seconds> <mode>: the measures
# of one saved recording, queued and then drained.
# signal_target <file name> <mode>: sets alvo and meta for a recording's
# measures (every measure of one recording carries the same ones).
signal_target() {
  local cnj salted mode="$2"
  if [ "$mode" = meeting ]; then alvo=reuniao; else alvo=aula; fi
  meta="{\"modo\":\"$mode\"}"
  cnj=$(cnj_in "$1")
  if [ -n "$cnj" ]; then
    if [ -n "${PROJETOS_SINAL_SAL:-}" ]; then
      salted=$(printf '%s%s' "$PROJETOS_SINAL_SAL" "$cnj" | sha256_of -)
      meta="{\"modo\":\"$mode\",\"caso_hash\":\"$(grouped "$salted")\"}"
    else
      signal_log "no caso_hash: the name has a lawsuit number but PROJETOS_SINAL_SAL is not set"
    fi
  fi
}
signal_recording() {
  local name alvo meta min
  if [ "${PROJETOS_SINAL_DESLIGADO:-}" = 1 ]; then signal_log "off (PROJETOS_SINAL_DESLIGADO=1): nothing queued"; return 0; fi
  [ -n "$2" ] || { signal_log "not queued: no hash"; return 1; }
  name=$(basename "$1")
  signal_target "$name" "${4:-class}"
  signal_enqueue "$2" reuniao_gravada 1 "$alvo" "$meta" "$name"
  min=$(awk -v d="${3:-}" 'BEGIN { if (d + 0 > 0) printf "%.1f", d / 60 }')
  if [ -n "$min" ]; then signal_enqueue "$2" minutos_gravados "$min" "$alvo" "$meta" "$name"; else signal_log "no minutos_gravados: no duration"; fi
  signal_drain
}
# signal_transcribed <file> <hex sha> <mode>: reuniao_transcrita (1), queued
# and drained, for a recording whose every side was transcribed. Called by
# transcribe.sh, never by stop. The same ref, alvo and meta as the recording's
# reuniao_gravada, so the panel pairs them. It takes no text: the transcript,
# like the title and the file name, has no way into the signal.
signal_transcribed() {
  local name alvo meta
  if [ "${PROJETOS_SINAL_DESLIGADO:-}" = 1 ]; then signal_log "off (PROJETOS_SINAL_DESLIGADO=1): reuniao_transcrita not queued"; return 0; fi
  [ -n "$2" ] || { signal_log "not queued: no hash"; return 1; }
  name=$(basename "$1")
  signal_target "$name" "${3:-class}"
  signal_enqueue "$2" reuniao_transcrita 1 "$alvo" "$meta" "$name"
  signal_drain
}
# signal_drain: sends what is queued. Prints nothing; the log says it all.
signal_drain() {
  local line code body rest sec metric n=0
  if [ "${PROJETOS_SINAL_DESLIGADO:-}" = 1 ]; then signal_log "off (PROJETOS_SINAL_DESLIGADO=1): nothing sent"; return 0; fi
  [ -s "$SIGNAL_Q" ] || return 0
  if [ -z "${PROJETOS_SINAL_URL:-}" ] || [ -z "${PROJETOS_SINAL_SECRET:-}" ]; then
    signal_log "kept $(wc -l < "$SIGNAL_Q" | tr -d ' '): PROJETOS_SINAL_URL or PROJETOS_SINAL_SECRET not set"; return 0
  fi
  signal_lock || { signal_log "not sent: queue locked"; return 1; }
  body="$DIR/signal-body.json"; rest="$SIGNAL_Q.rest"
  sec=${PROJETOS_SINAL_SECRET//\\/\\\\}; sec=${sec//\"/\\\"}
  (umask 077; : > "$rest")
  while IFS= read -r line || [ -n "$line" ]; do
    [ -n "$line" ] || continue
    metric=$(printf '%s' "$line" | sed -E 's/.*"metrica":"([a-z_]+)".*/\1/')
    (umask 077; printf '%s' "$line" > "$body")
    code=$(printf 'header = "X-Projetos-Secret: %s"\n' "$sec" \
      | curl -s -K - -o /dev/null -w '%{http_code}' --max-time 20 \
          -H 'Content-Type: application/json' --data-binary "@$body" \
          "${PROJETOS_SINAL_URL%/}/projetos/sinal" 2>/dev/null)
    case "$code" in
      200) signal_log "sent $metric"; n=$((n+1));;
      400) signal_log "dropped $metric: refused by the panel (400)";;
      # The first signal kept means the panel is down or refusing: the rest
      # stays queued untried (cat reads the loop's own input to the end). A
      # hanging panel would otherwise hold the lock 20 s per line, and a
      # recording ending meanwhile would give up queueing after 60 s.
      *) printf '%s\n' "$line" >> "$rest"; cat >> "$rest"
         signal_log "kept $(wc -l < "$rest" | tr -d ' '): http ${code:-none} on $metric"; break;;
    esac
  done < "$SIGNAL_Q"
  mv -f "$rest" "$SIGNAL_Q"; rm -f "$body"
  signal_unlock
  return 0
}
signals_pending() { if [ -s "$SIGNAL_Q" ]; then wc -l < "$SIGNAL_Q" | tr -d ' '; else echo 0; fi; }

restore_output() { local o; o=$(output_to_restore); [ -n "$o" ] && SwitchAudioSource -t output -s "$o" >/dev/null 2>&1; }

# other_recorders: pids of capture processes that are not Ipsio's recorder: an
# ffmpeg capturing through avfoundation (the BlackHole or screen device; its
# argv has indexes, never the device name) or an older recording script
# (aula-grava.sh). A second reader of the same BlackHole measured -inf (top of
# this file). ps runs before awk, so the filter never finds itself.
other_recorders() {
  local mine all; mine=$(cat "$PIDFILE" 2>/dev/null)
  all=$(ps -axo pid=,args= 2>/dev/null)
  printf '%s\n' "$all" | awk -v mine="$mine" '$1 != mine && $0 !~ /list_devices/ && (($0 ~ /ffmpeg/ && $0 ~ /avfoundation/) || $0 ~ /aula-grava/) { printf "%s%s", sep, $1; sep = " " }'
}

# doctor: checks the whole setup WITHOUT recording and without stopping at the
# first problem, so a new Mac learns everything that is missing in one pass.
# Same checks as the start preflight (one source of truth: the same functions
# and the same text keys). Exits 0 only when nothing required is missing.
# Calendar is optional and never counts as missing.
# The #state line names every item checked, by key: missing=a,b and ok=c,d.
# The app's setup window draws its checklist from those two lists.
# warn=a,b names what is worth knowing but never missing (the exit code does
# not change): automatic login off (after a restart nothing records until
# someone logs in) and another recorder alive. free_gb= and min_free_gb= give
# the free space and the start's minimum, so the app's preflight before a
# calendar meeting (#9) can size the disk for the meeting's length.
doctor() {
  local miss="" okk="" out="" VID AUD MICN MICI FREE PERM cal="" warn="" others
  bad() { miss="${miss:+$miss,}$1"; out="$out$(printf 'X   %s' "$(t "$2" "${3:-}" | sed -n 2p)")"$'\n'; }
  good() { okk="${okk:+$okk,}$1"; out="$out$(t doctor_item "$2")"$'\n'; }
  if safe_path "$DIR"; then good dir "$DIR"; else bad dir invalid_dir; fi
  if command -v ffmpeg >/dev/null 2>&1; then
    good ffmpeg ffmpeg
    AUD=$(index audio "BlackHole 2ch"); VID=$(index video "Capture screen 0")
    if [ -n "$AUD" ]; then good blackhole "BlackHole 2ch"; else bad blackhole no_blackhole; fi
    if [ -n "$VID" ]; then good screen "Capture screen 0"; else bad screen no_screen; fi
    # Without SwitchAudioSource and with no MICROPHONE set, the input cannot be
    # known: that item is reported below, not as a fake microphone problem.
    if [ "$MODE" = "meeting" ] && { [ -n "$MIC" ] || command -v SwitchAudioSource >/dev/null 2>&1; }; then
      MICN=$(microphone); MICI=""
      case "$MICN" in
        BlackHole*|"$DEVICE") bad microphone microphone_is_blackhole "$MICN";;
        *) [ -n "$MICN" ] && MICI=$(index audio "$MICN")
           if [ -n "$MICI" ]; then good microphone "$MICN"; else bad microphone no_microphone "$MICN"; fi;;
      esac
    fi
  else
    bad ffmpeg no_ffmpeg
  fi
  if command -v SwitchAudioSource >/dev/null 2>&1; then
    good switchaudio SwitchAudioSource
    if SwitchAudioSource -a -t output | grep -qxF "$DEVICE"; then good device "$DEVICE"; else bad device missing_device; fi
  else
    bad switchaudio no_switchaudio
  fi
  if mkdir -p "$FOLDER" 2>/dev/null; then
    good folder "$FOLDER"
    FREE=$(free_gb)
    if [ -n "$FREE" ] && [ "$FREE" -lt "$MIN_GB" ]; then bad disk disk_full "$FREE"; else good disk "${FREE:-?} GB"; fi
  else
    bad folder folder_inaccessible
  fi
  PERM="${TMPDIR:-/tmp}/ipsio-perm-$$.png"; rm -f "$PERM"
  screencapture -x -t png "$PERM" 2>/dev/null
  if [ -s "$PERM" ]; then good permission "screen permission"; else bad permission no_permission; fi
  rm -f "$PERM"
  [ -s "$DIR/calendar.url" ] && cal="${cal:+$cal,}ics"
  [ -s "$DIR/calendar.txt" ] && cal="${cal:+$cal,}list"
  [ -n "${CALENDAR_COMMAND:-}" ] && cal="${cal:+$cal,}command"
  [ "${CALENDAR_MACOS:-}" = 1 ] && cal="${cal:+$cal,}macos"
  if [ -n "$miss" ]; then t doctor_incomplete; else t doctor_ok; fi
  echo
  printf '%s' "$out"
  if [ -n "$cal" ]; then t doctor_calendar "$cal"; else t doctor_calendar_none; fi
  if [ -z "$(defaults read /Library/Preferences/com.apple.loginwindow autoLoginUser 2>/dev/null)" ]; then
    warn="autologin"; t doctor_no_autologin
  fi
  others=$(other_recorders)
  if [ -n "$others" ]; then warn="${warn:+$warn,}other_recorder"; t doctor_other_recorder "$others"; fi
  if [ -n "$miss" ]; then state verdict=SETUP_INCOMPLETE mode="$MODE" missing="$miss" ok="$okk" calendar="${cal:-none}" warn="$warn" free_gb="${FREE:-}" min_free_gb="$MIN_GB"; return 1; fi
  state verdict=SETUP_OK mode="$MODE" missing= ok="$okk" calendar="${cal:-none}" warn="$warn" free_gb="${FREE:-}" min_free_gb="$MIN_GB"
}

# ------------------------------------------------------------------- cut ---
# cut <recording> [meeting...]: one recording that ran across back-to-back
# meetings (a manual one, or a calendar one that someone kept going) becomes
# one file per meeting, next to it. The original is evidence (R7): it is only
# read, never renamed, trimmed or re-muxed; it stays read-only, with its hash.
# - Meetings: lines "YYYY-MM-DD HH:MM HH:MM Name" (calendar.txt, and what
#   CALENDAR_COMMAND prints), as arguments; none given, $DIR/calendar.txt; "-"
#   reads them from stdin. A line as ipsio-calendar prints it
#   ("YYYY-MM-DD HH:MM - HH:MM  Name  [list]") works too. A line not
#   understood refuses the whole cut: a skipped meeting would move a cut.
# - Where: the recording's wall-clock start to the second comes from its
#   .start (#8); without one, from the name (YYYY-MM-DD_HH-MM, to the minute).
#   Only meetings inside the recording count. Between two of them the cut is at
#   max(end of the first, start of the next): back-to-back meetings cut at the
#   shared minute, an overlapping one takes over at the first one's end (as the
#   calendar does when recording), and a gap stays with the first (a meeting
#   that ran late). A meeting entirely inside another one is no cut. The first
#   piece starts at 0 and the last one runs to the end: margins are kept.
# - How: ffmpeg -ss <s> -to <s> -i <original> -map 0 -c copy. No re-encoding
#   (every track, same quality, seconds per hour of video); a copy can only
#   start at a keyframe, so each piece may begin up to one keyframe early.
#   Nothing is lost at the cut; a second or two may appear in both pieces.
# - Each piece is named as a recording ("YYYY-MM-DD_HH-MM Name.mkv", the minute
#   it starts), gets its own .start and .sha256 and becomes read-only. No hook
#   and no panel signal: the minutes were already reported with the original.
# Date arithmetic is in awk on the wall-clock numbers (no GNU or BSD date
# flags), in the zone of the .start, the same as the calendar's.
cut_rec() {
  local A="$1" dir base ext st from off dur entries plan
  [ -n "$A" ] || { t cut_usage; state verdict=BAD_CUT; return 1; }
  shift
  [ -f "$A" ] || { t cut_no_file "$A"; state verdict=NO_FILE file="$A"; return 1; }
  [ -d "$DIR" ] || (umask 077; mkdir -p "$DIR")
  dir=$(dirname "$A"); base=$(basename "$A"); ext="${base##*.}"; [ "$ext" != "$base" ] || ext=mkv
  st=$(head -1 "$A.start" 2>/dev/null)
  if printf '%s' "$st" | grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([+-][0-9]{2}:[0-9]{2}|Z)$'; then
    from=start; off="${st:19}"; st="${st:0:19}"
  elif st=$(printf '%s' "$base" | grep -oE '^[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}'); then
    from=name; st="${st:0:10}T${st:11:2}:${st:14:2}:00"
    off=$(date +%z | sed -E 's/([+-][0-9]{2})([0-9]{2})$/\1:\2/')
  else
    t cut_no_start "$base"; state verdict=NO_START file="$A"; return 1
  fi
  dur=$(ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "$A" 2>/dev/null | head -1)
  if ! printf '%s' "$dur" | grep -qE '^[0-9]+(\.[0-9]+)?$' || awk "BEGIN{exit !($dur <= 0)}"; then
    t does_not_open "$base" "$(size_of "$A")"; state verdict=DOES_NOT_OPEN file="$A"; return 1
  fi
  if [ $# -gt 0 ] && [ "$1" != - ]; then entries=$(printf '%s\n' "$@")
  elif [ "${1:-}" = - ]; then entries=$(cat)
  else entries=$(cat "$DIR/calendar.txt" 2>/dev/null); fi
  # plan: "BAD<TAB>line", "NONE<TAB>n" or one "PIECE<TAB>from<TAB>to<TAB>minute<TAB>start<TAB>name"
  # per piece, in seconds of the original; "to" is "end" on the last one (an
  # empty field would vanish: read merges consecutive tabs).
  plan=$(printf '%s\n' "$entries" | awk -v st="$st" -v dur="$dur" '
    function dfc(y, m, d) { y -= (m <= 2); e = int(y / 400); yoe = y - e * 400
      doy = int((153 * (m + (m > 2 ? -3 : 9)) + 2) / 5) + d - 1
      return e * 146097 + yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy - 719468 }
    function civil(x,   z, e, doe, yoe, y, doy, mp, d, m, s) {
      z = int(x / 86400) + 719468; s = x % 86400; e = int(z / 146097); doe = z - e * 146097
      yoe = int((doe - int(doe / 1460) + int(doe / 36524) - int(doe / 146096)) / 365)
      y = yoe + e * 400; doy = doe - (365 * yoe + int(yoe / 4) - int(yoe / 100))
      mp = int((5 * doy + 2) / 153); d = doy - int((153 * mp + 2) / 5) + 1; m = mp + (mp < 10 ? 3 : -9); y += (m <= 2)
      CMIN = sprintf("%04d-%02d-%02d_%02d-%02d", y, m, d, int(s / 3600), int(s % 3600 / 60))
      CISO = sprintf("%04d-%02d-%02dT%02d:%02d:%02d", y, m, d, int(s / 3600), int(s % 3600 / 60), s % 60) }
    BEGIN { dur += 0; rsec = substr(st, 18, 2) + 0
      R = dfc(substr(st, 1, 4) + 0, substr(st, 6, 2) + 0, substr(st, 9, 2) + 0) * 86400 + substr(st, 12, 2) * 3600 + substr(st, 15, 2) * 60 + rsec; n = 0 }
    { l = $0; sub(/^[ \t]+/, "", l); sub(/[ \t\r]+$/, "", l)
      if (l == "" || l ~ /^#/) next
      sub(/  +\[[a-z]+\]( .*)?$/, "", l)                  # ipsio-calendar: [source] and link
      if (match(l, /^[0-9-]+ [0-9:]+ - /)) l = substr(l, 1, RLENGTH - 3) " " substr(l, RLENGTH + 1)
      if (l !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] [0-2][0-9]:[0-5][0-9] [0-2][0-9]:[0-5][0-9]( |$)/ || substr(l, 12, 2) + 0 > 23 || substr(l, 18, 2) + 0 > 23) { print "BAD\t" l; bad = 1; exit }
      day = dfc(substr(l, 1, 4) + 0, substr(l, 6, 2) + 0, substr(l, 9, 2) + 0) * 86400
      s = day + substr(l, 12, 2) * 3600 + substr(l, 15, 2) * 60 - R
      e = day + substr(l, 18, 2) * 3600 + substr(l, 21, 2) * 60 - R
      if (e <= s) e += 86400                              # crosses midnight, as in the list
      name = substr(l, 23); sub(/^ +/, "", name)
      if (e <= 0 || s >= dur) next                        # outside the recording
      # insertion sort by start, then end (no asort in the Mac awk)
      for (i = n; i > 0 && (S[i] > s || (S[i] == s && E[i] > e)); i--) { S[i+1] = S[i]; E[i+1] = E[i]; N[i+1] = N[i] }
      S[i+1] = s; E[i+1] = e; N[i+1] = name; n++ }
    END { if (bad) exit
      k = 0; last = -1e18
      for (i = 1; i <= n; i++) if (E[i] > last) { k++; KS[k] = S[i]; KE[k] = E[i]; KN[k] = N[i]; last = E[i] }
      p = 1; F[1] = 0; PN[1] = KN[1]
      for (i = 2; i <= k; i++) { b = (KE[i-1] > KS[i]) ? KE[i-1] : KS[i]; if (b >= dur) break; p++; F[p] = b; PN[p] = KN[i] }
      if (p < 2) { print "NONE\t" k; exit }
      for (i = 1; i <= p; i++) { civil(R + F[i]); printf "PIECE\t%d\t%s\t%s\t%s\t%s\n", F[i], (i < p ? sprintf("%d", F[i+1]) : "end"), CMIN, CISO, PN[i] } }')
  case "$plan" in
    BAD*) t cut_bad_entry "$(printf '%s' "$plan" | cut -f2-)"; state verdict=BAD_ENTRY file="$A"; return 1;;
    NONE*|"") t cut_nothing "$base" "$(printf '%s' "$plan" | cut -f2)"; state verdict=NOTHING_TO_CUT file="$A"; return 1;;
  esac
  local kind ss to minute iso name title out n made="" cuts="" lines="" count=0
  while IFS=$'\t' read -r kind ss to minute iso name; do
    [ "$kind" = PIECE ] || continue
    [ "$to" = end ] && to=""
    title=$(printf '%s' "$name" | tr '\n\r\t' '   ' | sed -E 's#[/:]#-#g; s/^ +| +$//g')
    out="$dir/$minute${title:+ $title}.$ext"; n=2
    while [ -e "$out" ] || [ -e "$out.start" ]; do out="$dir/$minute${title:+ $title} ($n).$ext"; n=$((n+1)); done
    # -ss/-to before -i: positions in the original's own timeline.
    if ! ffmpeg -nostdin -hide_banner -v error -n -ss "$ss" ${to:+-to "$to"} -i "$A" -map 0 -c copy -avoid_negative_ts make_zero "$out" < /dev/null >> "$DIR/cut.log" 2>&1 || [ ! -s "$out" ]; then
      rm -f "$out"
      printf '%s' "$made" | while IFS= read -r m; do [ -n "$m" ] && rm -f "$m" "$m.start"; done
      t cut_failed "$(basename "$out")"; state verdict=CUT_FAILED file="$A"; return 1
    fi
    printf '%s%s\n' "$iso" "$off" > "$out.start"
    made="$made$out"$'\n'; count=$((count+1))
    [ "$ss" = 0 ] || cuts="${cuts:+$cuts,}$ss"
    lines="$lines$(t cut_piece "$(basename "$out")" "$(hms "$ss")" "${to:+$(hms "$to")}")"$'\n'
  done <<< "$plan"
  # Evidence only once every piece is written: a failed run leaves nothing.
  printf '%s' "$made" | while IFS= read -r m; do
    [ -n "$m" ] || continue
    printf '%s  %s\n' "$(sha256_of "$m")" "$(basename "$m")" > "$m.sha256"
    chmod a-w "$m" "$m.sha256" "$m.start" 2>/dev/null
  done
  t cut_done "$count"
  printf '%s' "$lines"
  echo ""
  t detail "$(t detail_cut "$cuts" "$from")"
  state verdict=CUT pieces="$count" cuts="$cuts" start_from="$from" file="$A"
}
# hms <seconds>: H:MM:SS.
hms() { printf '%d:%02d:%02d' $(($1 / 3600)) $(($1 % 3600 / 60)) $(($1 % 60)); }

# ------------------------------------------------------------- open-link ---
# open-link <url> (#20): opens a calendar meeting in a clean browser window. A
# browser that restores its last session re-entered old meeting rooms and the
# room heard itself (echo). So, before opening, every OTHER meeting tab
# (Meet, Zoom, Teams, Webex) in OPEN_BROWSER is closed, back to front: the
# browser numbers windows and tabs by position, and closing tab 2 first would
# turn tab 3 into tab 2 and close the wrong one (from the last window down, and
# from the last tab down in each, nothing still to close moves). A tab already in
# this same meeting is kept, and then nothing new is opened: closing it would
# drop someone who joined early. Then the link opens in a new window.
# - Opt-in: OPEN_LINK='1' in the conf. Off, it opens and closes nothing. The app
#   calls it once per calendar meeting, OPEN_LINK_BEFORE_MIN (1) minute before
#   the start.
# - Only a meeting link is opened (the same services the calendar keeps), never
#   a file:// or any other address that a calendar entry might carry.
# - OPEN_BROWSER: a Chromium browser (Google Chrome, the default; Microsoft
#   Edge, Brave Browser), read and closed through osascript, opened with
#   open -na <browser> --args --new-window <url>.
OPEN_BROWSER=$(printf '%s' "${OPEN_BROWSER:-Google Chrome}" | tr -cd 'A-Za-z0-9 .-')
# meeting_url <url>: 0 when it is a meeting room link.
meeting_url() {
  printf '%s\n' "$1" | tr '[:upper:]' '[:lower:]' | grep -qE '^https://(meet\.google\.com/[a-z]{3,4}-[a-z]{4}-[a-z]{3,4}|([a-z0-9-]+\.)*zoom\.us/(j|my|w|s|wc)/|teams\.microsoft\.com/l/meetup-join/|teams\.live\.com/meet/|([a-z0-9-]+\.)*webex\.com/(meet|join|[a-z0-9-]+/j\.php))'
}
# room <url>: what identifies the room (no scheme, query, fragment or final /).
room() { printf '%s\n' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's#^https?://##; s/[?#].*$//; s#/+$##'; }
# browser_tabs: "window<TAB>tab<TAB>url" for every tab of OPEN_BROWSER, by
# position (1 = front); nothing when it is not running (nothing to close, and
# asking would launch it).
browser_tabs() {
  osascript -e "if application \"$OPEN_BROWSER\" is running then
  tell application \"$OPEN_BROWSER\"
    set out to \"\"
    repeat with wi from 1 to (count of windows)
      repeat with ti from 1 to (count of tabs of window wi)
        set out to out & wi & (character id 9) & ti & (character id 9) & (URL of tab ti of window wi) & (character id 10)
      end repeat
    end repeat
    return out
  end tell
end if" 2>/dev/null
}
# close_order <room>: reads browser_tabs lines and prints "window tab" for each
# meeting tab of another room, in the order to close them: back to front.
close_order() {
  local w tb u
  while IFS=$'\t' read -r w tb u; do
    case "$w$tb" in ''|*[!0-9]*) continue;; esac
    meeting_url "$u" || continue
    [ "$(room "$u")" = "$1" ] && continue
    echo "$w $tb"
  done | sort -k1,1nr -k2,2nr
}
open_link() {
  local url="${1:-}" want tabs order kept=0 closed=0 w tb u
  [ -n "$url" ] || { t open_link_usage; state verdict=BAD_LINK; return 1; }
  if [ "${OPEN_LINK:-0}" != 1 ]; then t open_link_off; state verdict=OPEN_LINK_OFF opened=0 closed=0; return 0; fi
  meeting_url "$url" || { t open_link_bad; state verdict=BAD_LINK opened=0 closed=0; return 1; }
  want=$(room "$url")
  tabs=$(browser_tabs)
  # The same room already open is kept: the person may already be in it.
  while IFS=$'\t' read -r _ _ u; do
    [ -n "$u" ] && meeting_url "$u" && [ "$(room "$u")" = "$want" ] && kept=1
  done <<< "$tabs"
  order=$(printf '%s\n' "$tabs" | close_order "$want")
  while read -r w tb; do
    [ -n "$w" ] || continue
    osascript -e "tell application \"$OPEN_BROWSER\" to close tab $tb of window $w" >/dev/null 2>&1 && closed=$((closed+1))
  done <<< "$order"
  if [ "$kept" = 1 ]; then t open_link_already "$closed"; state verdict=ALREADY_OPEN opened=0 closed="$closed"; return 0; fi
  if ! open -na "$OPEN_BROWSER" --args --new-window "$url" >/dev/null 2>&1; then
    t open_link_failed; state verdict=OPEN_FAILED opened=0 closed="$closed"; return 1
  fi
  t open_link_done "$closed"; state verdict=OPENED opened=1 closed="$closed"
}

main() {
case "$1" in
  start)
    if recording; then t already_recording; state verdict=ALREADY_RECORDING; exit 0; fi
    # Private: conf may hold a token in CALENDAR_COMMAND, the cache has titles and links.
    [ -d "$DIR" ] || (umask 077; mkdir -p "$DIR")
    safe_path "$DIR" || { t invalid_dir; state verdict=INVALID_DIR; exit 1; }
    # --- preflight, fail closed: every item below REFUSES with a verdict ---
    VID=$(index video "Capture screen 0"); AUD=$(index audio "BlackHole 2ch")
    [ -z "$AUD" ] && { t no_blackhole; state verdict=NO_BLACKHOLE; exit 1; }
    [ -z "$VID" ] && { t no_screen; state verdict=NO_SCREEN; exit 1; }
    # Microphone only in meeting mode: a class is listening, a meeting needs
    # YOUR voice, which does not go through BlackHole. Asked for and absent REFUSES.
    MICN=""; MICI=""
    if [ "$MODE" = "meeting" ]; then
      MICN=$(microphone)
      case "$MICN" in BlackHole*|"$DEVICE") t microphone_is_blackhole "$MICN"; state verdict=MICROPHONE_IS_BLACKHOLE; exit 1;; esac
      [ -n "$MICN" ] && MICI=$(index audio "$MICN")
      [ -z "$MICI" ] && { t no_microphone "$MICN"; state verdict=NO_MICROPHONE; exit 1; }
    fi
    SwitchAudioSource -a -t output | grep -qxF "$DEVICE" || { t missing_device; state verdict=MISSING_DEVICE; exit 1; }
    mkdir -p "$FOLDER" || { t folder_inaccessible; state verdict=FOLDER_INACCESSIBLE; exit 1; }
    FREE=$(free_gb)
    if [ -n "$FREE" ] && [ "$FREE" -lt "$MIN_GB" ]; then t disk_full "$FREE"; state verdict=DISK_FULL free_gb="$FREE"; exit 1; fi
    PERM="${TMPDIR:-/tmp}/ipsio-perm-$$.png"; rm -f "$PERM"
    screencapture -x -t png "$PERM" 2>/dev/null
    [ -s "$PERM" ] || { t no_permission; state verdict=NO_PERMISSION; exit 1; }
    rm -f "$PERM"
    WARN=""
    pmset -g batt 2>/dev/null | grep -q "Battery Power" && WARN=$(t battery_warning)
    # --- launch ---
    BASE="$FOLDER/$(date +%Y-%m-%d_%H-%M)${TITLE:+ $TITLE}"; OUT="$BASE.mkv"; n=2
    while [ -e "$OUT" ]; do OUT="$BASE ($n).mkv"; n=$((n+1)); done
    SwitchAudioSource -c -t output > "$ORIG_OUTPUT"
    SwitchAudioSource -t output -s "$DEVICE" >/dev/null 2>&1
    rm -f "$LEVEL" "$LEVEL_MIC"
    # -thread_queue_size 1024 before each avfoundation input: ffmpeg's old default
    # input queue (8 packets) is small for a live device, and when the encoder
    # lags for a moment avfoundation drops packets ("Thread message queue
    # blocking"), which is a gap in the screen or the sound. ffmpeg 9 refuses it
    # on an input and nothing records, so ask this ffmpeg first.
    QUEUE="-thread_queue_size 1024"
    ffmpeg -nostdin -v quiet $QUEUE -f lavfi -i anullsrc -t 0.01 -f null - >/dev/null 2>&1 || QUEUE=""
    METER="asetnsamples=n=48000,astats=metadata=1:reset=10,ametadata=print:key=lavfi.astats.Overall.RMS_level:direct=1:file="
    if [ "$MODE" = "meeting" ]; then
      # Meeting: track 1 = mix (computer + microphone), 2 = computer only (the
      # others), 3 = microphone only (you).
      # Separate tracks let a transcription know who spoke. aresample async
      # absorbs the drift between the two clocks (BlackHole and the microphone
      # are different devices). The microphone has its own meter: that is what
      # flags a dead microphone while the computer sound is fine. The main
      # meter reads the COMPUTER branch, never the mix: on the mix, your own
      # voice (or room noise) would hide a silent BlackHole, which is exactly
      # the failure this meter exists to catch.
      nohup ffmpeg -nostdin -y $QUEUE -f avfoundation -capture_cursor 1 -framerate 12 -i "$VID:$AUD" \
        $QUEUE -f avfoundation -i ":$MICI" \
        -filter_complex "[0:a]aresample=48000:async=1000,aformat=channel_layouts=stereo,asplit=3[s1][s2][s3];[1:a]aresample=48000:async=1000,aformat=channel_layouts=stereo,asplit=3[m1][m2][m3];[s1][m1]amix=inputs=2:duration=first:normalize=0[mix];[s3]${METER}${LEVEL}[meto];[m3]${METER}${LEVEL_MIC}[mico]" \
        -map 0:v -map "[mix]" -map "[s2]" -map "[m2]" -c:v h264_videotoolbox -b:v 4M -pix_fmt yuv420p -c:a aac -b:a 128k "$OUT" \
        -map "[meto]" -f null - -map "[mico]" -f null - \
        > "$LOG" 2>&1 &
    else
      nohup ffmpeg -nostdin -y $QUEUE -f avfoundation -capture_cursor 1 -framerate 12 -i "$VID:$AUD" \
        -map 0:v -map 0:a -c:v h264_videotoolbox -b:v 4M -pix_fmt yuv420p -c:a aac -b:a 128k "$OUT" \
        -map 0:a -af "${METER}${LEVEL}" -f null - \
        > "$LOG" 2>&1 &
    fi
    PID=$!
    # The wall-clock start to the second, with its UTC offset, next to the
    # recording (<file>.start): a copy loses the birth time and the name only
    # has the minute, and a transcript aligned to the clock needs the second.
    date +%Y-%m-%dT%H:%M:%S%z | sed -E 's/([+-][0-9]{2})([0-9]{2})$/\1:\2/' > "$OUT.start"
    echo "$PID" > "$PIDFILE"
    echo "$OUT" > "$FILEREC"
    echo "$MODE" > "$MODEREC"
    nohup caffeinate -dimsu -w "$PID" >/dev/null 2>&1 &
    sleep 2
    if ! kill -0 "$PID" 2>/dev/null; then
      rm -f "$PIDFILE" "$OUT.start"; restore_output
      t did_not_start; tail -c 400 "$LOG"; state verdict=DID_NOT_START; exit 1; fi
    MICOK=1
    if [ "$MODE" = "meeting" ]; then
      # Up to 4 s for the first microphone sample. Dead does NOT stop the
      # recording: the others are coming in, and in a meeting with nobody at
      # the Mac, losing everything because of the microphone is worse than
      # recording without it. But the verdict says so, and the app turns yellow.
      for _ in 1 2 3 4; do [ -n "$(last_sample "$LEVEL_MIC")" ] && break; sleep 1; done
      # No sample at all in 4 s also counts as dead: a silent meter is no proof
      # of a live microphone (fail closed).
      if [ -z "$(last_sample "$LEVEL_MIC")" ] || mic_dead "$LEVEL_MIC"; then MICOK=0; fi
    fi
    if [ "$MICOK" = 0 ]; then t microphone_dead_start "$(basename "$OUT")" "$MICN"
    elif [ "$MODE" = "meeting" ]; then t recording_meeting "$(basename "$OUT")" "$MICN"
    else t recording "$(basename "$OUT")"; fi
    [ -n "$WARN" ] && echo "$WARN"
    echo ""
    t detail "$(t detail_start "$PID" "$(SwitchAudioSource -c -t output)" "${FREE:-?}" "$MODE")"
    MSTATE=OK; [ "$MICOK" = 0 ] && MSTATE=DEAD
    BATT=0; [ -n "$WARN" ] && BATT=1
    state verdict=RECORDING mode="$MODE" microphone="$MSTATE" battery="$BATT" file="$OUT"
    ;;
  level)
    # Reads the LAST sample of the live meter. Cheap: one grep.
    recording || { t not_recording; state verdict=NOT_RECORDING; exit 1; }
    LAST=$(last_sample "$LEVEL")
    T=$(elapsed); SZ=$(size_of "$(current_file)"); FREE=$(free_gb); HOURS=$(( ${FREE:-0} * 10 / 18 ))
    RM=$(recording_mode); MICS=""; MS=0
    if [ "$RM" = "meeting" ]; then
      MS=$(trailing_silence "$LEVEL_MIC" "$MIC_DEAD_DB")
      # Microphone meter silent while the computer one writes: counts as dead
      # since the start, not as "no measurement" (fail closed).
      [ -z "$(last_sample "$LEVEL_MIC")" ] && MS=$(samples "$LEVEL" | wc -l | tr -d ' ')
      MICS=" mic=$(last_sample "$LEVEL_MIC") mic_silence=$MS"
    fi
    # The meter gets one sample per second. Nothing new for METER_STALE_S
    # while ffmpeg is alive (device unplugged or hogged, coreaudiod restarted)
    # is silence: not "measuring" forever, nor the last good value repeated.
    AGE=$(file_age "$LEVEL" || file_age "$PIDFILE")
    if [ "${AGE:-0}" -gt "$METER_STALE_S" ]; then
      t meter_stalled "$AGE"; echo ""; t detail "$(t recorded "$T" "$SZ")"
      state "verdict=NO_SOUND mode=$RM silence=$AGE time=$T size=$SZ disk_h=$HOURS$MICS"; exit 2
    fi
    if [ -z "$LAST" ]; then t measuring; echo ""; t detail "$(t recorded "$T" "$SZ")"; state "verdict=MEASURING mode=$RM silence=0 time=$T size=$SZ disk_h=$HOURS$MICS"; exit 0; fi
    # astats writes ONE sample per second, each over the window of the last
    # 10 s (reset=10 is the window, not the step; measured: 57 samples in
    # 64 s). Consecutive samples below -60 dB at the end = seconds of silence.
    SIL=$(trailing_silence "$LEVEL" "$SILENCE_DB")
    verdict "$LAST"; RC=$?
    [ "$SIL" -gt 0 ] && t silent_for "$SIL"
    [ "$RM" = "meeting" ] && [ "$MS" -gt 0 ] && t microphone_dead "$MS"
    echo ""
    t detail "$(t detail_level "$LAST" "$T" "$SZ" "${FREE:-?}" "$HOURS")"
    [ "$RM" = "meeting" ] && t detail "$(t detail_mic "$(last_sample "$LEVEL_MIC")")"
    state "verdict=$(classify "$LAST") mode=$RM silence=$SIL time=$T size=$SZ disk_h=$HOURS$MICS"
    exit $RC
    ;;
  check)
    # volumedetect prints at INFO level: with -v error NOTHING comes out.
    A=$(current_file)
    [ -f "$A" ] || { t not_recording; state verdict=NOT_RECORDING; exit 1; }
    ffprobe -v error -select_streams a -show_entries stream=codec_name -of default=noprint_wrappers=1 "$A" | grep -q codec_name || { t no_track; state verdict=NO_SOUND; exit 2; }
    # In a meeting, track 0 is the mix: measure track 1 (computer only), or
    # your voice passes for the others' sound.
    TR=0; [ "$(recording_mode)" = "meeting" ] && TR=1
    VD=$(ffmpeg -nostdin -hide_banner -nostats -i "$A" -map "0:a:$TR" -af volumedetect -f null - 2>&1)
    MEAN=$(echo "$VD" | grep -oE 'mean_volume: *-?[0-9.]+' | grep -oE -- '-?[0-9.]+$')
    MAX=$(echo "$VD" | grep -oE 'max_volume: *-?[0-9.]+' | grep -oE -- '-?[0-9.]+$')
    [ -n "$MEAN" ] || { t too_early; state verdict=TOO_EARLY; exit 1; }
    verdict "$MEAN"; RC=$?
    echo ""
    t detail "$(t detail_check "$MEAN" "$MAX" "$(elapsed)" "$(size_of "$A")")"
    state verdict="$(classify "$MEAN")" mean="$MEAN" peak="$MAX"
    exit $RC
    ;;
  stop)
    if [ -f "$PIDFILE" ]; then
      # The pid file goes away BEFORE the kill: the app's watchdog reads "pid
      # file present with a dead process" as a crash, and between ffmpeg ending
      # and the rm there was up to 1 s of window (a normal stop once popped
      # "THE RECORDING STOPPED BY ITSELF" and offered to record again).
      P=$(cat "$PIDFILE"); rm -f "$PIDFILE"
      if is_recorder "$P"; then
        kill -INT "$P" 2>/dev/null   # SIGINT: ffmpeg closes the file cleanly
        for _ in 1 2 3 4 5; do is_recorder "$P" || break; sleep 1; done
        # A long file on a slow disk may still be closing (flush, cues,
        # duration): keep waiting while it grows, up to 60 s more. A kill -9
        # there leaves a file without duration, which reads as DOES_NOT_OPEN.
        F=$(current_file); PREV=-1
        for _ in $(seq 1 30); do
          is_recorder "$P" || break
          NOW=$(wc -c < "$F" 2>/dev/null | tr -d ' '); [ "${NOW:-0}" = "$PREV" ] && break
          PREV=${NOW:-0}; sleep 2
        done
        is_recorder "$P" && kill -9 "$P" 2>/dev/null   # only if still alive; the mkv survives
      fi
    fi
    restore_output
    A=$(current_file)
    if [ -n "$A" ] && [ -f "$A" ]; then
      RMODE=$(recording_mode)
      D=$(ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "$A" 2>/dev/null)
      DUR=$(echo "${D:-0}" | awk '{h=int($1/3600); mi=int(($1%3600)/60); if(h>0) printf "%dh%02dmin", h, mi; else if (mi>0) printf "%d min", mi; else printf "%d s", int($1)}')
      read -r CLASS PCT AVG <<< "$(sound_summary "$LEVEL")"
      case "$CLASS" in
        SILENT) SND=$(t sum_silent "$PCT"); TIT=saved_silent;;
        GAPS) SND=$(t sum_gaps "$((100-PCT))" "$AVG"); TIT=saved_gaps;;
        LOW) SND=$(t sum_low "$AVG"); TIT=saved;;
        OK) SND=$(t sum_ok "$AVG" "$PCT"); TIT=saved;;
        *) SND=$(t no_measure); TIT=saved;;
      esac
      MICCL=""
      if [ "$(recording_mode)" = "meeting" ]; then
        read -r MICCL MICPCT <<< "$(mic_summary "$LEVEL_MIC")"
        case "$MICCL" in
          DEAD) SND="$SND, $(t mic_sum_dead "$MICPCT")"; [ "$TIT" = saved ] && TIT=saved_mic_dead;;
          OK) SND="$SND, $(t mic_sum_ok)";;
        esac
      fi
      if [ -z "$D" ] || awk "BEGIN{exit !(${D:-0} <= 0)}"; then
        rm -f "$FILEREC" "$MODEREC"
        # A cut file is the one that most needs evidence: the .sha256 and the
        # hook run on it too (with no duration, so no minutes are reported).
        after_save "$A" "" "$RMODE"
        t does_not_open "$(basename "$A")" "$(size_of "$A")"; echo ""; t detail "$(t detail_stop "$(SwitchAudioSource -c -t output)")"; state verdict=DOES_NOT_OPEN file="$A"; exit 1
      fi
      # Forget the file once it is dealt with: a second stop (the app runs one
      # at launch when the output is stuck on Ipsio) must not save it again
      # and re-run the hook on it.
      rm -f "$FILEREC" "$MODEREC"
      after_save "$A" "$D" "$RMODE"
      t "$TIT"
      t saved_body "$(basename "$A")" "$DUR" "$(size_of "$A")" "$SND" "$(dirname "$A")"
      echo ""
      t detail "$(t detail_stop "$(SwitchAudioSource -c -t output)")"
      state "verdict=SAVED sound=$CLASS silence_pct=$PCT mean=$AVG${MICCL:+ microphone=$MICCL} duration=$DUR file=$A"
    else
      t was_not_recording; state verdict=NOT_RECORDING
    fi
    ;;
  status)
    if recording; then
      A=$(current_file)
      echo "RECORDING (pid $(cat "$PIDFILE"), $(recording_mode)) -> $A"
      [ -f "$A" ] && t recorded "$(elapsed)" "$(size_of "$A")"
      bash "$0" level | head -1
    else t stopped; fi
    ;;
  test)
    # A dress rehearsal in one click: records 10 s with a sentence spoken by
    # the Mac, measures the file, stops, deletes it and gives the verdict. It
    # only proves the Mac -> BlackHole path (and, in meeting mode, the
    # microphone); the speaker inside Zoom/Teams is proven live, on the day.
    if recording; then t already_recording; state verdict=ALREADY_RECORDING; exit 1; fi
    S=$(IPSIO_TITLE="test" bash "$0" start); RC=$?
    if [ $RC -ne 0 ]; then echo "$S"; exit $RC; fi
    MICN=$(microphone)
    sleep 2
    # The Mac's default voice follows the system language, and an American
    # voice reading Portuguese is unintelligible: in pt use Luciana (pt_BR).
    if [ "$L" = "pt" ] && say -v '?' 2>/dev/null | grep -q '^Luciana '; then say -v Luciana "teste de gravação: um, dois, três, quatro, cinco" 2>/dev/null
    else say "recording test: one, two, three, four, five" 2>/dev/null; fi
    sleep 3
    A=$(current_file)
    IPSIO_TEST_TAKE=1 bash "$0" stop >/dev/null
    # Meeting: the sentence must reach the COMPUTER track (1), not just the
    # mix; the microphone hears the speaker and would pass a broken BlackHole.
    if [ "$MODE" = "meeting" ]; then MEAN=$(track_mean "$A" 1); MICM=$(track_mean "$A" 2)
    else MEAN=$(track_mean "$A" 0); MICM=""; fi
    HAS_VIDEO=$(ffprobe -v error -select_streams v -show_entries stream=codec_name -of csv=p=0 "$A" 2>/dev/null)
    rm -f "$A" "$A.start" "$FILEREC"
    [ -z "$HAS_VIDEO" ] && { t test_no_video; state verdict=TEST_NO_VIDEO; exit 1; }
    if [ -z "$MEAN" ] || [ "$(classify "$MEAN")" = "NO_SOUND" ]; then t test_no_sound; state verdict=TEST_NO_SOUND; exit 2; fi
    if [ "$MODE" = "meeting" ]; then
      if [ -z "$MICM" ] || [ "$MICM" = "-inf" ] || awk "BEGIN{exit !($MICM < $MIC_DEAD_DB)}"; then
        t test_no_microphone "$MICN"; state verdict=TEST_NO_MICROPHONE mean="$MEAN" mic="${MICM:-}"; exit 2; fi
      t test_ok_meeting "$MICN"
      echo ""; t detail "$(t detail_test_mic "$MEAN" "$MICM")"
      state verdict=TEST_OK mode=meeting mean="$MEAN" mic="$MICM"
    else
      t test_ok
      echo ""; t detail "$(t detail_test "$MEAN")"
      state verdict=TEST_OK mode=class mean="$MEAN"
    fi
    ;;
  folder) echo "$FOLDER";;
  title) echo "$TITLE";;
  output) SwitchAudioSource -c -t output;;
  device) echo "$DEVICE";;
  language) echo "$L";;
  mode) echo "$MODE";;
  microphone) microphone;;
  doctor) doctor; exit $?;;
  # alarm <reason> [file]: the app's alarm went off; runs ON_ALARM (see on_alarm).
  alarm)
    case "${2:-}" in silence|microphone|died|not_started|missed|preflight|open_failed) ;; *) echo "usage: ipsio.sh alarm silence|microphone|died|not_started|missed|preflight|open_failed [file]"; state verdict=BAD_ALARM; exit 1;; esac
    on_alarm "$2" "${3:-$(current_file)}"
    state verdict=ALARM reason="$2" hook="$([ -n "${ON_ALARM:-}" ] && echo 1 || echo 0)"
    ;;
  # cut <recording> [meeting...]: one file per meeting, the original untouched.
  cut) shift; cut_rec "$@"; exit $?;;
  # open-link <url>: the meeting in a clean browser window, if OPEN_LINK=1 (#20).
  open-link) shift; open_link "$@"; exit $?;;
  # signals: sends what is queued for the office panel, says what is left.
  signals) signal_drain; echo "pending $(signals_pending)"; state signals_pending="$(signals_pending)";;
  *) echo "usage: ipsio.sh start|level|check|status|stop|test|doctor|alarm|signals|cut|open-link|folder|title|output|device|language|mode|microphone";;
esac
}

# IPSIO_ONLY_FUNCTIONS=1 loads the functions without running anything (that is
# how the tests exercise preflight and summaries with no Mac, no ffmpeg and no
# BlackHole).
[ -n "${IPSIO_ONLY_FUNCTIONS:-}" ] || main "$@"
