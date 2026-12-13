#!/usr/bin/env fish
# Einmalig: Signierschlüssel für den Transcribe-Fork anlegen und als
# GitHub-Secrets eintragen, danach GitHub Actions im Fork einschalten.
# Aufruf:  fish transcribe-signing-setup.fish

set REPO daweedy115-sys/android_transcribe_app
set DIR ~/.transcribe-signing
set KS $DIR/release.keystore

for c in keytool gh openssl base64
    if not command -q $c
        echo "Fehlt: $c. Einmalig installieren: sudo pacman -S jdk-openjdk github-cli openssl"
        exit 1
    end
end

if not gh auth status >/dev/null 2>&1
    echo "Einmalig bei GitHub anmelden (Browser öffnet sich):"
    gh auth login --web --git-protocol https; or exit 1
end

mkdir -p $DIR; and chmod 700 $DIR
if test -e $KS
    echo "Vorhandener Schlüssel wird weiterverwendet: $KS"
    set PASS (cat $DIR/pass)
else
    set PASS (openssl rand -hex 24)
    echo $PASS >$DIR/pass; and chmod 600 $DIR/pass
    keytool -genkeypair -keystore $KS -storetype PKCS12 -alias release \
        -keyalg RSA -keysize 4096 -validity 10000 \
        -storepass $PASS -keypass $PASS -dname "CN=Transcribe Fork"; or exit 1
    chmod 600 $KS
end

echo "Secrets eintragen ..."
base64 -w0 $KS | gh secret set KEYSTORE_BASE64 -R $REPO; or exit 1
gh secret set KEY_ALIAS -R $REPO -b release; or exit 1
gh secret set KEY_PASS -R $REPO -b $PASS; or exit 1
gh secret set STORE_PASS -R $REPO -b $PASS; or exit 1

echo "GitHub Actions im Fork einschalten ..."
if not gh api -X PUT repos/$REPO/actions/permissions -F enabled=true -f allowed_actions=all >/dev/null
    echo "Ging nicht automatisch. Bitte im Browser einschalten:"
    echo "  https://github.com/$REPO/actions  (grüner Button 'I understand my workflows, go ahead and enable them')"
end

echo
echo "Fertig. WICHTIG: Den Ordner $DIR sichern (z. B. auf einen Stick)."
echo "Ohne diesen Schlüssel lassen sich spätere Updates nicht über die installierte App installieren."
