# Layla: lokale Pipeline und Möglichkeiten

Stand: 13.12.2026. Gerät: Android 17 / ColorOS 17, Layla 8.0.0-alpha3 (Android).
Ziel: vollständig lokaler deutscher Sprachchat in Layla plus Überblick, was Layla darüber hinaus lokal kann.

Kennzeichnung der Aussagen:

- **[Q]** belegt durch öffentliche Quelle (Link in der Zeile oder unter [Quellen](#quellen)).
- **[T]** in diesem Projekt getestet/gemessen (Logs, Builds, Commits in diesem Repo).
- **[N]** beruht nur auf Aussage des Nutzers, nicht unabhängig geprüft.

---

## 1. Gesamtbild

```
 Mikrofon
   │  Layla nimmt selbst auf (EXTRA_AUDIO_SOURCE, Segmented Session)            [T]
   ▼
 STT  ── "native" ──► Android RecognitionService = Transcribe-Fork (dieses Repo)  [T]
   │                  Modell: Nemotron 3.5 ASR Streaming 0.6B, Deutsch            [T][N]
   │     "on-device" ► Laylas eingebautes Whisper/Sherpa (fest hinterlegte Modelle) [Q][T]
   ▼
 LLM  (lokales GGUF auf dem Handy, oder PC über Layla Server / OpenAI-kompatibel)  [Q]
   │
   ├── Agenten (Trigger pro Nachricht, nach Antwort, alle N Antworten, CRON, MCP,
   │            direkt per SDK: layla.agents.run)                                [Q]
   │     └─ Tools: HTTP, Provide Context, MCP-Tools, Layla-SDK-Funktionen          [Q]
   ├── Bild/Video: Stable-Diffusion-App / Local Dream, Wan, NeoDragon             [Q]
   ▼
 TTS  ── Standardstimme = Zonos-Mini-App (lokal, Deutsch)                         [N]
         Alternativen: Android-System-TTS, OpenAI-kompatibler Server, AllTalk v2  [Q]
```

---

## 2. Spracherkennung (STT)

### 2.1 Zwei Wege in Layla

| Modus | Engine | Modelle | Quelle |
|---|---|---|---|
| on-device | eingebautes Whisper/Sherpa | fest in der App hinterlegt, kein Import eigener Modelle; Modellordner liegt im privaten App-Speicher (`/data/user/0/com.layla/files/app-data/voice-chat/`), ohne Root nicht erreichbar | [Q] Changelog v7.8.0, [T] APK-Strings/Log |
| native | Android-Standard-`RecognitionService` (der unter `voice_recognition_service` gesetzte Dienst, nicht zwingend Google) | beliebig, hier Transcribe-Fork | [Q] Changelog v7.8.0, [T] |

- Seit v7.8.0 (18.11.2026): Voice-Chat-Einstellungen mit expliziter Wahl „on-device“ / „native“. [Q]
- Seit v7.8.1 (27.11.2026): Diagnose-Bereich in den Voice-Chat-Einstellungen (Mikrofon starten, Ergebnis ansehen). [Q]
- Layla nutzt für „native“ die Bibliothek [expo-speech-recognition](https://github.com/jamsch/expo-speech-recognition). Im Chat/Sprachanruf läuft sie im Dauer-Modus (`SEGMENTED_SESSION`, `AUDIO_SOURCE`, Sprache `de-DE`): Layla nimmt selbst auf und reicht das Audio über eine Pipe an den Dienst. [T] (Strings aus der Layla-APK, logcat)

### 2.2 Transcribe-Fork (dieses Repo, Branch `query-all-packages`)

Upstream: [notune/android_transcribe_app](https://github.com/notune/android_transcribe_app) v0.2.3. Änderungen im Fork, jeweils mit Grund:

| Commit | Änderung | Grund |
|---|---|---|
| [b5885ff](https://github.com/daweedy115-sys/android_transcribe_app/commit/b5885ff) | `QUERY_ALL_PACKAGES` im Manifest | Android prüft die Mikrofon-Berechtigung des Aufrufers innerhalb des Dienstes; ohne Paket-Sichtbarkeit scheitert die Prüfung (`startListening received from a caller without permission RECORD_AUDIO`). Upstream gibt nur Tastaturen frei. Sayboard/K6nele deklarieren dieselbe Berechtigung aus demselben Grund. [T][Q] |
| [1aec7d8](https://github.com/daweedy115-sys/android_transcribe_app/commit/1aec7d8) | Build manuell startbar | GitHub Actions im Fork |
| [2c43c8d](https://github.com/daweedy115-sys/android_transcribe_app/commit/2c43c8d) | `EXTRA_AUDIO_SOURCE` auswerten | Layla liefert Audio selbst; Upstream ignorierte die Pipe und öffnete das eigene Mikrofon („Speech recognizer did not read the supplied audio pipe“). Portiert aus [upstream PR #105](https://github.com/notune/android_transcribe_app/pull/105). [T] |
| [7d26e87](https://github.com/daweedy115-sys/android_transcribe_app/commit/7d26e87) | Ergebnisse so liefern, wie angefordert (Partial/Segment), Anfrage loggen | Aufrufer im Segment-Modus verwerfen normale Ergebnisse. [T] |
| [18dc2e4](https://github.com/daweedy115-sys/android_transcribe_app/commit/18dc2e4) | Im Segment-Modus Text ~0,7 s nach jeder Sprechpause liefern, Sitzung offen halten, am Ende Rest + „Sitzung beendet“ | Layla erwartet nach jeder Pause sofort Text und startet den Durchgang neu; späte Ergebnisse wurden verworfen (Log: Text nach 1,5 s fertig, Abbruch durch Layla 2 ms später). [T] |
| [c18724a](https://github.com/daweedy115-sys/android_transcribe_app/commit/c18724a) | Neue Rückrufe in die R8-Keep-Liste | R8 hatte die nur nativ aufgerufenen Methoden entfernt → Absturz beim Zurückgeben des Textes. [T] |
| [37795fd](https://github.com/daweedy115-sys/android_transcribe_app/commit/37795fd) | transcribe-cpp 0.4.0 → 0.6.0 | 0.4.0 lehnte `nemotron-3.5-asr-streaming-0.6b` als „unsupported architecture“ ab und fiel still auf das mitgelieferte Parakeet zurück. [T] |

Ergebnis: Push-to-Talk und Sprachchat im Layla-Chat funktionieren auf Deutsch mit Nemotron. [N] (Bestätigung des Nutzers am 13.12.2026, ohne Log)

### 2.3 Einschränkungen (STT)

- **Transkriptions-Mini-App** funktioniert im native-Modus absichtlich nicht („im nativen Modus nicht verfügbar, lokales Modell nötig“). Layla-Einschränkung, von außen nicht änderbar. [T]
- **Eigenes Modell im on-device-Modus**: nicht möglich ohne Root, nicht dokumentiert. Mit dem native-Weg nicht nötig. [T]
- **Android 17 hat keinen Einstellungsbildschirm** mehr für den Standard-Erkennungsdienst; Setzen nur per adb oder Shizuku (beschrieben in [upstream PR #105](https://github.com/notune/android_transcribe_app/pull/105)). [Q]
- **Updates**: Upstream-Updates kommen nicht automatisch in den Fork. Das Original-APK hat eine andere Signatur; ein Wechsel zum Original geht nur mit Deinstallation und entfernt die Fixes. [T]
- **HeliBoard**: Mikrofontaste öffnet den System-Sprachdialog (`RECOGNIZE_SPEECH`-Activity); eine Tastatur bekommt von dort kein Ergebnis direkt zurück, daher Zwischenablage. Direkter Weg: Transcribe-IME aktivieren (siehe 7.4). [T]

---

## 3. Sprachausgabe (TTS)

| Weg | Lokal auf dem Handy | Deutsch | Quelle |
|---|---|---|---|
| Zonos-Mini-App als Standardstimme | ja | ja | [N] |
| Android-System-TTS (z. B. [SherpaTTS](https://f-droid.org/packages/org.woheller69.ttsengine/) + Piper-Stimme) | ja | ja | [Q] |
| OpenAI-kompatibler Server (`audio/speech`: OpenAI, Kokoro-FastAPI, openedai-speech, LocalAI) | nein (PC/Netz) | je nach Server | [Q] v7.7.0 |
| AllTalk-v2-Server (URL, Proxy-Header, Timeout) | nein | je nach Modell | [Q] v7.7.0 |
| Phonon 31M, PocketTTS | ja | nein (Englisch) | [Q] v7.7.0 |
| ElevenLabs | nein (Cloud) | ja | [Q] v7.8.0-alpha1 |

Einrichtung Zonos [N]: Einstellungen → Text-to-Speech → **Standardstimme** = Zonos. Die globale Einstellung stand vorher auf Google; zusätzlich pro Charakterkarte die Stimme setzen, sonst greift die Karteneinstellung.

Relevante Layla-Funktionen [Q]:
- Antworten werden vollständig vorgelesen, bevor After-Reply-Agenten laufen (v7.8.0).
- Barge-in: Layla beim Sprechen per Sprache unterbrechen, benötigt Voice-Chat-Mini-App (v7.6.0).
- Push-to-Talk: Taste halten startet sofort, Loslassen sendet (v7.6.0).
- „Send voice as audio“: Aufnahme statt Transkript an das Modell (v7.6.0; mit Sherpa-Voice-Chat ab v7.7.0-alpha3).

---

## 4. Bild- und Videogenerierung (SD)

Alles lokal auf dem Handy. [Q]

- **Stable-Diffusion-App / Local Dream**: SDXL-Safetensors importierbar (v7.7.0); Krea 2 als Basismodell beim Import von Safetensors/GGUF/LoRA auf Android (v7.8.0-alpha4); Custom-Fine-Tunes von MOSS, Qwen Image 2.1, Flux 2 Klein importierbar (v7.7.0-alpha4).
- **NPU**: Z-Image-Turbo, Flux.2 Klein, Qwen Image 2.1 auf der NPU, benötigt Snapdragon 8 Elite (v7.6.0).
- **Tag-Vorschläge** in Prompt-Feldern, Tags-Manager-App; Mini-Apps können Tag-Wörterbücher lesen/bearbeiten, Vorschlags-API (v7.8.0).
- **Video**: Wan-Modelle on-device (experimentell, v7.8.0); NeoDragon (Qualcomm), optional Upscaling auf 1024 × 640 (v7.6.0).
- Per SDK nutzbar: Bildgenerierung (TypeScript-SDK), NeoDragon, Nightmare Mobile, ACE-Step-Musik, Tag-APIs (Python-SDK, v7.8.0).
- Parallax-Modelle: in Layla vorhanden laut Nutzer. [N]

---

## 5. Decision

- Öffentlich dokumentiert ist die **Intent-Klassifikation** als Agenten-Trigger: „Layla runs intent classification on your input and triggers this agent depending on what intent is detected“ ([Deep dive into Layla Agents](https://blog.layla-network.ai/post/deep-dive-into-layla-agents)). [Q]
- Bei MCP-Tools entscheidet das LLM selbst, wann ein Tool aufgerufen wird (Tool-Signaturen im System-Prompt) ([Full MCP support](https://blog.layla-network.ai/post/full-mcp-support-in-layla)). [Q]
- Ein eigenständiges „Decision“-Modell auf dem Gerät: im Changelog und Blog nicht unter diesem Namen gefunden. [N]

---

## 6. Agenten, Trigger, SDK, MCP, Python

### 6.1 Klarstellung: Agenten brauchen keinen Timer

Die verbreitete Annahme, Agenten in Layla ließen sich nur über Timer/Intervalle auslösen, ist falsch. Timer (CRON) sind **ein** Trigger unter mehreren und kamen erst später dazu (v7.6.0, Okt. 2026). Nachrichtenbasierte Trigger gibt es seit mindestens Okt. 2025.

| Trigger | Wann | Quelle |
|---|---|---|
| Intent | Intent-Klassifikation der Eingabe | [Q] Blog „Deep dive“ (01.10.2025) |
| Regex | Eingabe passt auf Regex, Treffer = Input des ersten Tools | [Q] ebd. |
| Phrase | Phrase in der Nachricht (case-insensitive) | [Q] ebd. |
| Date/Time Detected | Datum/Uhrzeit in der Nachricht | [Q] ebd. |
| Is Voice Mode | Sprachmodus aktiv | [Q] ebd. |
| MCP / Layla Tool Trigger | LLM ruft Tool auf (AND/OR/NOT-Verknüpfung) | [Q] ebd., Blog „How to enable Agents“ |
| Alle obigen | „run on each input and output message in your chats“ | [Q] ebd. |
| After-Reply | nach jeder Antwort (z. B. Memory Collection) | [Q] v7.8.0 |
| Alle N Antworten | optionaler Agent (Auto-collect Memories), aus per Default | [Q] v7.7.0 |
| CRON / Zeitplan | z. B. täglich 8 Uhr; Task Manager: nächster Lauf, manuell ausführen, deaktivieren | [Q] v7.6.0 |
| Manuell | „run it on demand“ im Task Manager; Test-Agents-UI | [Q] v7.6.0 |
| SDK / Mini-App | Mini-App bzw. Python-SDK ruft Layla-Funktionen direkt auf, z. B. `send_out_of_band_message` parallel zum Chat (Demo: D20-Würfel-Agent) | [Q] v7.6.0 |
| SDK: `layla.agents.run(agent, options?)` | Mini-App startet einen Agenten direkt, per `agent_id` (gespeicherter oder eingebauter Agent, z. B. Workspace-Shell) oder mit vollständiger Agent-JSON (eigene Agenten in der Mini-App) | [Q] layla-sdk 8.0.2 |

Agent-Aufbau [Q]: Trigger → Kette von Tools (Ausgabe eines Tools = Eingabe des nächsten) → **Provide Context** schreibt das Ergebnis in den LLM-Kontext. Parameter fest oder vom LLM erzeugt. Tools u. a. HTTP Request, Send Email, Schedule Event, Web Reader, DuckDuckGo News, Shell, Web Search (Shell und Web Search seit v7.7.0 per Default aus). Agentenläufe zeigen seit v7.7.0 Schritte, Fortschritt, Input, Output, Fehler.

Aktivierung [Q]: Mini-App **Agents** installieren. Für eigene Charaktere: Charakter-Editor → Advanced → „Select Agents“; nur ausgewählte Agenten sind aktiv.

### 6.2 MCP

- Layla ist **MCP-Client** und verbindet sich mit externen MCP-Servern (auch auf dem eigenen PC). [Q]
- Ablauf: Mini-App **MCP Support** → Server-URL eintragen → „Discover Tools“ → Tool wählen → „Create Agent“ → Agent am Charakter unter Advanced → „Select Agents“ aktivieren. [Q]
- Seit v7.7.0: MCP-Agenten werden wiederverwendet statt dupliziert; MCP-Support-Button im Agents-Header. [Q]
- Hinweis aus der Quelle: Tool-Signaturen kosten Kontext; kleine Modelle wählen Tools nicht immer korrekt. [Q]
- Layla als MCP-Server: nicht dokumentiert.

### 6.3 SDKs

| SDK | Sprache | Zweck | Quelle |
|---|---|---|---|
| [`@layla-network/sdk`](https://github.com/l3utterfly/layla-sdk) | TypeScript | Mini-Apps in Laylas WebView; OpenAI-förmige API ohne API-Key (Host-Bridge). Bereiche: Chat-Completions, Streaming, Engine-Wahl, Sessions/Verlauf, geplante Chat-Nachrichten, Chat-Events, Memories, Personas, Charaktere, TTS-Wiedergabe/Audiodateien, Hintergrund-Audio, Bildgenerierung, Dateien | [Q] README |
| Python-SDK (Python-App aus der Apps-Liste) | Python | Chat-Completions inkl. Reasoning und Tool-Calls, Bild-Tag-APIs, Nightmare Mobile, NeoDragon, ACE-Step, Benachrichtigungen planen/auflisten/abbrechen | [Q] v7.8.0 / v7.8.0-alpha3 |
| Geplante Agenten | – | haben Zugriff auf alle Funktionen des Layla-SDK | [Q] v7.6.0 |

**Agenten per SDK starten (`@layla-network/sdk` ≥ 8.0.2)** [Q]: `layla.agents.run(agent, options?)` ([API-Referenz](https://github.com/l3utterfly/layla-sdk/blob/main/.agents/layla-sdk/references/sdk-api.md#agents)). Im Bridge-Protokoll ist das der Befehl `run_agent` mit genau einem von `agent_id` (auf dem Host gespeicherter oder eingebauter Agent) oder `agent` (vollständige Agent-Definition als JSON), optional `input` und `params`. Fortschritt kommt als `agent_started`, `tool_started`, `tool_progress`, `tool_finished`; die Antwort `on_run_agent_response` enthält `run_id`, `agent_id`, `agent_name`, `output`, `error`, `img_path` (Typdeklarationen in [`dist/index.d.ts`](https://cdn.jsdelivr.net/npm/@layla-network/sdk@8.0.2/dist/index.d.ts)). Damit sind Agenten vollständig ereignisgesteuert aus einer Mini-App auslösbar, ohne Timer.

Das SDK-Repo enthält zusätzlich ein Agent-Skill-Bundle, mit dem Coding-Agenten (Claude Code, Codex, OpenCode) Mini-Apps erzeugen können. [Q]

Weitere SDK-Bausteine für Steuerung neben `agents.run`: `send_out_of_band_message`, Chat-Events, geplante Chat-Nachrichten, SDK-Zugriff für geplante Agenten. [Q]

### 6.4 Layla Server (PC)

- Wrapper um `llama-server` oder ein beliebiges OpenAI-kompatibles Backend, Verbindung zum Handy per QR-Code über WebRTC, ohne Portfreigabe. [Q] [Repo](https://github.com/l3utterfly/Layla-Server)
- Release nur für Windows; unter Linux aus dem Quellcode (Node.js ≥ 18):

```fish
sudo pacman -S --needed nodejs npm git
git clone https://github.com/l3utterfly/Layla-Server.git
cd Layla-Server
npm install
npm start
```

Ein GGUF-Modell gehört in `models/`. STT/TTS/Bild/MCP sind laut README nicht Teil des Servers.

- Layla Desktop: kein öffentliches Repo, Alpha nur als Windows-Web-Installer.

---

## 7. Einrichtung (CachyOS, fish)

### 7.1 Werkzeuge

```fish
sudo pacman -S --needed android-tools github-cli jdk-openjdk openssl unzip binutils
```

Am Handy: Entwickleroptionen → USB-Debugging an, bei ColorOS zusätzlich „Über USB installieren“. Handy anschließen, Dialog „USB-Debugging zulassen“ bestätigen. Prüfen: `adb devices`.

### 7.2 Signierschlüssel und Secrets (einmalig)

```fish
fish docs/layla/scripts/transcribe-signing-setup.fish
```

Legt `~/.transcribe-signing/` an, setzt die Secrets `KEYSTORE_BASE64`, `KEY_ALIAS`, `KEY_PASS`, `STORE_PASS` im Fork und schaltet GitHub Actions ein. **`~/.transcribe-signing/` sichern**; ohne den Schlüssel lassen sich Updates nicht über die installierte App installieren.

### 7.3 Transcribe-Fork installieren und als Standard setzen

Automatisch (lädt neueste APK vom Branch `query-all-packages`, installiert, liest Layla-Schnittstellen nur lesend aus, zeichnet einen Push-to-Talk-Test auf):

```fish
fish docs/layla/scripts/layla-chat-stt.fish
```

Manuell:

```fish
cd ~/Downloads; and unzip -o app-release-apk-v0.2.3.zip
# nur beim Wechsel vom Original-APK (andere Signatur):
adb uninstall dev.notune.transcribe
adb install -r android_transcribe_app_v0.2.3.apk
# Transcribe einmal öffnen, Mikrofon erlauben, Modell (Nemotron) laden, dann:
adb shell settings put secure voice_recognition_service dev.notune.transcribe/.VoiceRecognitionService
adb shell settings get secure voice_recognition_service
```

### 7.4 Optional: HeliBoard ohne Zwischenablage

```fish
adb shell ime enable dev.notune.transcribe/.RustInputMethodService
# rückgängig:
adb shell ime disable dev.notune.transcribe/.RustInputMethodService
```

### 7.5 In Layla

1. Layla ≥ v7.8.1.
2. Voice-Chat-Einstellungen → Spracherkennung **native**.
3. Diagnose-Bereich: deutschen Satz sprechen, Ergebnis prüfen.
4. Text-to-Speech → Standardstimme **Zonos**; zusätzlich in der Charakterkarte setzen. [N]
5. Chat: Push-to-Talk und Sprachanruf testen.

### 7.6 Diagnose bei Problemen

Nur lesend, drei Phasen (STT-App direkt, HeliBoard, Layla), Klartext-Auswertung in `zusammenfassung.txt`:

```fish
fish docs/layla/scripts/layla-stt-diagnose.fish
```

Kurzer Log-Mitschnitt:

```fish
adb logcat -v time -T 1 | grep -iE "OfflineVoiceInput|transcribe|RecognitionService|SpeechRecognizer|layla" | tee ~/stt-test.txt
```

| Logzeile | Bedeutung |
|---|---|
| `startListening received from a caller without permission android.permission.RECORD_AUDIO` | Paket-Sichtbarkeit fehlt (Original-APK statt Fork) oder Dienst nicht als Standard gesetzt |
| `Speech recognizer did not read the supplied audio pipe` | Dienst ignoriert `EXTRA_AUDIO_SOURCE` (alte Fork-Version) |
| `unsupported architecture` | Engine zu alt für das Modell, Fallback auf Parakeet |
| `FATAL EXCEPTION` in `dev.notune.transcribe` | Absturz im Dienst, Log hochladen |

Skripte: [`scripts/`](scripts/). Hinweis: Auf CachyOS ist `ls` ein Alias auf `eza`; die Skripte nutzen deshalb Globs und `command cat`.

---

## 8. Offen / nicht belegt

- Ob das mitgelieferte Parakeet-Modell unter transcribe-cpp 0.6.0 weiter lädt: ungetestet, nur relevant, falls Nemotron nicht lädt.
- Eigenständiges „Decision“-Modell: keine öffentliche Quelle gefunden. [N]
- Parallax-Modelle: keine öffentliche Quelle gefunden. [N]
- Transport-Arten für MCP (stdio/SSE/HTTP): nicht dokumentiert, Quelle nennt nur „remote MCP server URL“.
- Layla-Quellcode ist nicht öffentlich; Aussagen zum internen Verhalten stammen aus Changelog, Blog, APK-Strings und logcat.
- Changelog-Feed wurde bis v7.6.0-alpha2 gelesen; ältere Einträge nicht ausgewertet.

---

## Quellen

- Layla Changelog: <https://changelog.layla-cloud.com/> (Feed: <https://changelog.layla-cloud.com/feed.xml>), relevante Versionen: [v7.8.1](https://changelog.layla-cloud.com/#v7-8-1), [v7.8.0](https://changelog.layla-cloud.com/#v7-8-0), [v7.7.0](https://changelog.layla-cloud.com/#v7-7-0), [v7.6.0](https://changelog.layla-cloud.com/#v7-6-0)
- Blog „Deep dive into Layla Agents“ (01.10.2025): <https://blog.layla-network.ai/post/deep-dive-into-layla-agents>
- Blog „Full MCP support in Layla“ (30.09./14.10.2025): <https://blog.layla-network.ai/post/full-mcp-support-in-layla>
- Blog „How to enable Agents, Functions, and Tool-calling in Layla“ (01.10.2025): <https://blog.layla-network.ai/post/how-to-enable-agents-functions-and-tool-calling-in-layla>
- Layla SDK: <https://github.com/l3utterfly/layla-sdk>, npm `@layla-network/sdk` 8.0.2, [API-Referenz Agents](https://github.com/l3utterfly/layla-sdk/blob/main/.agents/layla-sdk/references/sdk-api.md#agents)
- Layla Server: <https://github.com/l3utterfly/Layla-Server>
- Website/Downloads: <https://www.layla-network.ai/download>
- Discord (Alphas, Support): <https://discord.gg/x546YJ6nYC>
- expo-speech-recognition: <https://github.com/jamsch/expo-speech-recognition>
- Transcribe upstream: <https://github.com/notune/android_transcribe_app>, [PR #105](https://github.com/notune/android_transcribe_app/pull/105)
- Sayboard (QUERY_ALL_PACKAGES-Begründung): <https://github.com/ElishaAz/Sayboard>, [K6nele-service #9](https://github.com/Kaljurand/K6nele-service/issues/9)
- Android 17 Background-Audio-Hardening: <https://developer.android.com/about/versions/17/changes/bg-audio>
