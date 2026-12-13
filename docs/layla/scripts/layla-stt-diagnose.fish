#!/usr/bin/env fish
# Layla / HeliBoard STT-Diagnose für ColorOS 17 (Android 17)
# NUR LESEND: verändert keine Einstellungen am Handy.
# Aufruf:  fish layla-stt-diagnose.fish

set -g OUT ~/layla-stt-diagnose-(date +%Y%m%d-%H%M%S)
mkdir -p $OUT
set -g REPORT $OUT/zusammenfassung.txt
set -g LOGSECS 30

function _out
    echo $argv[2..-1] >>$REPORT
    switch $argv[1]
        case head
            set_color --bold cyan
        case ok
            set_color green
        case warn
            set_color yellow
        case bad
            set_color red
        case '*'
            set_color normal
    end
    echo $argv[2..-1]
    set_color normal
end
function hdr; _out head ""; _out head "== $argv =="; end
function ok; _out ok "  OK      $argv"; end
function warn; _out warn "  PRÜFEN  $argv"; end
function bad; _out bad "  PROBLEM $argv"; end
function note; _out note "          $argv"; end

# adb shell ohne \r, Fehler unterdrückt
function ash
    adb shell $argv 2>/dev/null | string replace -a \r ''
end

# ---------- 0. Voraussetzungen ----------
hdr "Verbindung"
if not command -q adb
    bad "adb ist nicht installiert. Einmalig ausführen: sudo pacman -S android-tools"
    exit 1
end
set -l devs (adb devices 2>/dev/null | string match -r '^\S+\s+device$')
set -l unauth (adb devices 2>/dev/null | string match -r '^\S+\s+unauthorized$')
if test (count $unauth) -gt 0
    bad "Handy nicht freigegeben. Am Handy den Dialog 'USB-Debugging zulassen' bestätigen und Skript neu starten."
    exit 1
end
if test (count $devs) -eq 0
    bad "Kein Handy gefunden. USB-Debugging an? Kabel steckt? Modus 'Dateiübertragung' gewählt?"
    exit 1
end
if test (count $devs) -gt 1
    bad "Mehr als ein Gerät verbunden. Bitte nur das Handy anschließen."
    exit 1
end

set -l rel (ash getprop ro.build.version.release)
set -l sdk (ash getprop ro.build.version.sdk)
set -l rom (ash getprop ro.build.version.oplusrom)
test -z "$rom"; and set rom (ash getprop ro.build.display.id)
ok "Verbunden: "(ash getprop ro.product.model)", Android $rel (SDK $sdk), $rom"

# Rohdaten sichern
ash pm list packages >$OUT/pakete.txt
ash settings list secure >$OUT/settings_secure.txt
ash dumpsys input_method >$OUT/dumpsys_input_method.txt
ash dumpsys accessibility >$OUT/dumpsys_accessibility.txt
ash dumpsys deviceidle whitelist >$OUT/deviceidle_whitelist.txt

# ---------- 1. Apps finden ----------
hdr "Apps"
set -l all (string replace 'package:' '' <$OUT/pakete.txt)
set -g LAYLA (string match -rie 'layla' -- $all)
set -g HELI (string match -rie 'heliboard|helium314' -- $all)
if test (count $LAYLA) -gt 0
    ok "Layla gefunden: $LAYLA"
else
    bad "Layla nicht gefunden (kein Paket mit 'layla' im Namen)."
end
if test (count $HELI) -gt 0
    ok "HeliBoard gefunden: $HELI"
else
    warn "HeliBoard nicht installiert."
end

# ---------- 2. Spracherkennung (RecognitionService) ----------
hdr "Standard-Spracherkennung (das nutzt Layla/HeliBoard für Android-STT)"
set -l rsvc (ash cmd package query-services --brief -a android.speech.RecognitionService | string match -r '\S+/\S+' | string trim)
printf '%s\n' $rsvc >$OUT/recognition_services.txt
set -l vrs (ash settings get secure voice_recognition_service)
note "Installierte Spracherkennungsdienste:"
for s in $rsvc
    note "  - $s"
end
set -g STTPKGS
if test -z "$vrs"; or test "$vrs" = null
    bad "Es ist KEIN Standard-Spracherkennungsdienst eingestellt. Dann bekommt Layla keine Android-STT."
else
    set -l vpkg (string split -m1 / -- $vrs)[1]
    if not contains -- $vpkg $all
        bad "Eingestellt ist $vrs, aber diese App ist nicht (mehr) installiert."
    else if string match -qri 'google|oplus|heytap|coloros|oppo|breeno|nearme' -- $vpkg
        bad "Eingestellt ist $vrs (Google/ColorOS), NICHT deine eigene STT. Typisch nach einem Update zurückgesetzt."
    else
        ok "Eingestellt ist $vrs"
        set -a STTPKGS $vpkg
    end
end
for s in $rsvc
    set -l p (string split -m1 / -- $s)[1]
    if not string match -qri 'google|oplus|heytap|coloros|oppo|breeno|nearme' -- $p
        contains -- $p $STTPKGS; or set -a STTPKGS $p
    end
end

set -l ract (ash cmd package query-activities --brief -a android.speech.action.RECOGNIZE_SPEECH | string match -r '\S+/\S+' | string trim)
note "Apps, die 'Spracheingabe'-Dialoge anbieten (RECOGNIZE_SPEECH):"
for a in $ract
    note "  - $a"
end

# ---------- 3. Tastatur ----------
hdr "Tastatur / Spracheingabe-Tastatur"
set -l ime (ash settings get secure default_input_method)
set -l imes (ash settings get secure enabled_input_methods | string split ':' | string replace -r ';.*' '')
if test (count $HELI) -gt 0; and string match -q "$HELI*" -- $ime
    ok "Aktive Tastatur: $ime"
else
    warn "Aktive Tastatur ist $ime (nicht HeliBoard)."
end
note "Aktivierte Tastaturen:"
for i in $imes
    note "  - $i"
    set -l p (string split -m1 / -- $i)[1]
    if test "$p" != "$HELI"; and not string match -qri 'google|oplus|heytap|coloros|oppo|nearme|sohu|baidu' -- $p
        contains -- $p $STTPKGS; or set -a STTPKGS $p
    end
end

# ---------- 4. Bedienungshilfen ----------
hdr "Bedienungshilfen (falls deine STT Text per Accessibility einfügt)"
set -l a11y (ash settings get secure enabled_accessibility_services | string split ':')
if test -z "$a11y"; or test "$a11y" = null
    note "Keine Bedienungshilfe aktiv."
else
    for a in $a11y
        note "  aktiv: $a"
    end
end
set -l apm (ash settings get secure advanced_protection_mode)
if test "$apm" = 1
    warn "Erweiterter Schutz (Advanced Protection) scheint AN. Der sperrt fremde Bedienungshilfen."
end

# ---------- 5. Berechtigungen je App ----------
hdr "Berechtigungen"
set -l check $LAYLA $HELI $STTPKGS
for p in $check
    test -z "$p"; and continue
    ash dumpsys package $p >$OUT/dumpsys_package_$p.txt
    set -l tsdk (string match -r 'targetSdk=\d+' <$OUT/dumpsys_package_$p.txt | head -1)
    set -l mic (string match -r 'android.permission.RECORD_AUDIO: granted=\w+' <$OUT/dumpsys_package_$p.txt | head -1)
    set -l micop (ash appops get $p RECORD_AUDIO)
    set -l ovl (ash appops get $p SYSTEM_ALERT_WINDOW)
    set -l bucket (ash am get-standby-bucket $p)
    note ""
    note "$p ($tsdk)"
    if string match -q '*granted=true' -- $mic
        ok "Mikrofon erlaubt"
    else if test -n "$mic"
        bad "Mikrofon NICHT erlaubt ($mic)"
    else
        note "Mikrofon: nicht angefordert"
    end
    if string match -qr 'ignore|deny|errored' -- "$micop"
        bad "Mikrofon per AppOps blockiert: $micop"
    end
    if string match -qr 'allow' -- "$ovl"
        ok "Über anderen Apps anzeigen: erlaubt"
    else if contains -- $p $STTPKGS; and string match -qr 'ignore|deny|errored' -- "$ovl"
        warn "Über anderen Apps anzeigen: NICHT erlaubt ($ovl)"
    end
    if string match -q -- "*$p*" (cat $OUT/deviceidle_whitelist.txt)
        ok "Akku-Optimierung: ausgenommen"
    else
        warn "Akku-Optimierung aktiv (Standby-Bucket $bucket). ColorOS kann den Dienst beenden."
    end
end

# ---------- 6. Live-Test in drei Phasen ----------
hdr "Live-Test (3 Phasen, je $LOGSECS Sekunden)"
set -g PHASES "Referenz: eigene STT-App direkt" "HeliBoard: Mikrofontaste im Textfeld" "Layla: Android-Spracheingabe"
set -g HOWTO "Öffne deine STT-App selbst und diktiere dort etwas (das sollte funktionieren)." \
    "Öffne irgendein Textfeld (z. B. Notizen), drücke in HeliBoard die Mikrofontaste und sprich." \
    "Öffne Layla und löse dort die Android-Spracheingabe aus (nicht den eingebauten Offline-Voice-Input) und sprich."
for n in 1 2 3
    _out head ""
    _out head "Phase $n: $PHASES[$n]"
    _out note "$HOWTO[$n]"
    read -P "Enter drücken, dann innerhalb von $LOGSECS s am Handy ausführen ... " dummy
    timeout $LOGSECS adb logcat -v threadtime -T 1 >$OUT/logcat_phase$n.txt 2>/dev/null
    ok "Phase $n aufgezeichnet ("(count (cat $OUT/logcat_phase$n.txt))" Zeilen)"
end

# Fehlermuster: Muster | Klartext
set -g PATS \
    'AudioHardening' \
    'without permission android.permission.RECORD_AUDIO' \
    'no selected voice recognition service|bind to recognition service failed|not bound to recognition' \
    'inactive InputConnection' \
    'Untrusted touch' \
    'Permission Denial' \
    '(oplus|athena|startup).*(prevent|forbid|refuse|block|intercept)' \
    'AudioRecord.*(error|fail|denied|invalid)|startRecording.*fail' \
    'FATAL EXCEPTION'
set -g TEXTS \
    "Android-17 Audio-Hardening: Dienst im Hintergrund ohne Vordergrund-Dienst, Audio wird verweigert" \
    "Aufrufende App hat keine Mikrofon-Berechtigung" \
    "Spracherkennungsdienst wird nicht gefunden/gebunden" \
    "Textfeld verliert beim Diktat den Fokus (z. B. fokussierbares Overlay)" \
    "Overlay blockiert Touches auf das Textfeld" \
    "System verweigert einen Zugriff (Permission Denial)" \
    "ColorOS blockiert einen App-/Dienst-Start (Autostart / Start durch andere Apps)" \
    "Mikrofonaufnahme startet nicht" \
    "Eine App ist abgestürzt"

hdr "Auswertung pro Phase"
set -l diffs
for k in (seq (count $PATS))
    set -l inphase
    for n in 1 2 3
        set -l lines (string match -rie -- $PATS[$k] <$OUT/logcat_phase$n.txt | head -2)
        if test (count $lines) -gt 0
            set -a inphase $n
            bad "Phase $n ($PHASES[$n]): $TEXTS[$k]"
            for l in $lines
                note "  > "(string sub -l 160 -- $l)
            end
        end
    end
    # Unterschied: tritt in 2 oder 3 auf, aber nicht in der Referenz
    if not contains 1 $inphase
        for n in 2 3
            contains $n $inphase; and set -a diffs "$PHASES[$n]: $TEXTS[$k]"
        end
    end
end

note ""
note "Lebenszeichen deiner STT-App je Phase (Logzeilen mit ihrem Paketnamen):"
for p in $STTPKGS
    set -l c
    for n in 1 2 3
        set -a c (string match -i -- "*$p*" <$OUT/logcat_phase$n.txt | count)
    end
    note "  $p: Referenz $c[1] | HeliBoard $c[2] | Layla $c[3]"
    for n in 2 3
        if test $c[1] -gt 0; and test $c[$n] -eq 0
            set -a diffs "$PHASES[$n]: deine STT-App ($p) taucht im Log gar nicht auf, sie wird also nicht gestartet/gebunden"
        end
    end
end

hdr "Unterschied zur funktionierenden Referenz"
if test (count $diffs) -eq 0
    warn "Kein klarer Unterschied gefunden. Bitte den Ordner trotzdem schicken."
else
    for d in $diffs
        bad $d
    end
end

hdr "Fertig"
_out note "Alles liegt in: $OUT"
_out note "Bitte zusammenfassung.txt im Chat hochladen (bei Bedarf auch die logcat_phase*.txt)."
