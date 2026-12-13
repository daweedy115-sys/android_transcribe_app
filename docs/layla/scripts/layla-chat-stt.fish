#!/usr/bin/env fish
# Ein Skript für alles:
#  1. lädt die neueste Transcribe-Fork-APK von GitHub und installiert sie über die alte
#  2. liest aus der installierten Layla-App, welche Sprach-Schnittstellen sie nutzt (nur lesen)
#  3. zeichnet einen Push-to-Talk-Test im Layla-Chat auf
# Am Handy wird außer der Transcribe-Installation nichts verändert.
# Aufruf:  fish layla-chat-stt.fish

set REPO daweedy115-sys/android_transcribe_app
set BRANCH query-all-packages
set OUT ~/layla-chat-stt-(date +%Y%m%d-%H%M%S)
mkdir -p $OUT

for c in adb gh unzip strings
    if not command -q $c
        echo "Fehlt: $c. Einmalig: sudo pacman -S android-tools github-cli unzip binutils"
        exit 1
    end
end
if test (count (adb devices | string match -r '^\S+\s+device$')) -ne 1
    echo "Genau ein Handy per USB mit freigegebenem USB-Debugging anschließen."
    exit 1
end

# --- 1. Transcribe aktualisieren ---
echo "== Transcribe-APK holen =="
set RUN (gh run list -R $REPO -b $BRANCH -L 1 --json databaseId -q '.[0].databaseId')
set STATE (gh run list -R $REPO -b $BRANCH -L 1 --json status,conclusion -q '.[0].status+" "+.[0].conclusion')
if test "$STATE" != "completed success"
    echo "Der neueste Build ist noch nicht fertig ($STATE). In ein paar Minuten erneut starten."
    exit 1
end
gh run download $RUN -R $REPO -n app-release-apk-v0.2.3 -D $OUT/apk; or exit 1
set APK $OUT/apk/*.apk
set APK $APK[1]
adb install -r $APK; or begin
    echo "Installation fehlgeschlagen (siehe oben)."
    exit 1
end
echo "Transcribe aktualisiert (Build $RUN)."

# --- 2. Layla untersuchen (nur lesen) ---
echo "== Layla untersuchen =="
adb shell dumpsys package com.layla | string match -r 'versionName=\S+' | head -1 >$OUT/layla-version.txt
command cat $OUT/layla-version.txt
mkdir -p $OUT/layla-apk
for p in (adb shell pm path com.layla | string replace 'package:' '' | string trim)
    adb pull $p $OUT/layla-apk/ >/dev/null
end
set PAT 'audio.?pipe|AUDIO_SOURCE|SEGMENTED|segment_?results|PARTIAL_RESULTS|partialResults|onResults|results_recognition|RESULTS_RECOGNITION|createSpeechRecognizer|createOnDeviceSpeechRecognizer|android\.speech|nativeStt|native.?speech|speech.?recogni|sherpa|whisper|parakeet|nemo|transducer|huggingface\.co/[^ ]*(asr|stt|whisper|sherpa|parakeet)'
for a in $OUT/layla-apk/*.apk
    unzip -o -q $a 'classes*.dex' 'assets/*.bundle' 'assets/*.hbc' -d $OUT/layla-unz 2>/dev/null
end
find $OUT/layla-unz -type f -exec strings -n 6 {} + 2>/dev/null | grep -iE "$PAT" | sort -u >$OUT/layla-strings.txt
echo (count (command cat $OUT/layla-strings.txt))" passende Stellen gefunden."
rm -rf $OUT/layla-apk $OUT/layla-unz

# --- 3. Push-to-Talk-Test aufzeichnen ---
echo
echo "== Test =="
echo "Gleich 40 Sekunden Aufzeichnung. Dann im Layla-CHAT einmal Push-to-Talk:"
echo "Taste halten, einen deutschen Satz sagen, loslassen, kurz warten."
read -P "Enter drücken zum Starten ... " dummy
timeout 40 adb logcat -v time -T 1 >$OUT/logcat-full.txt 2>/dev/null
grep -iE "OfflineVoiceInput|android_transcribe|RecognitionService|SpeechRecognizer|ReactNativeJS|LaylaAudio|sherpa" $OUT/logcat-full.txt >$OUT/logcat-stt.txt

# Ein Paket zum Hochladen
command cat $OUT/layla-version.txt $OUT/layla-strings.txt >$OUT/hochladen.txt
echo "----- LOG -----" >>$OUT/hochladen.txt
command cat $OUT/logcat-stt.txt >>$OUT/hochladen.txt
echo
echo "Fertig. Bitte diese eine Datei hochladen: $OUT/hochladen.txt"
