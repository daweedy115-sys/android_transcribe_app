package dev.notune.transcribe;

import android.content.ContextParams;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.media.AudioFormat;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.ParcelFileDescriptor;
import android.os.RemoteException;
import android.speech.RecognitionService;
import android.speech.RecognizerIntent;
import android.speech.SpeechRecognizer;
import android.util.Log;

import java.util.ArrayList;

/**
 * Exposes the offline transcriber as a system speech-to-text provider via
 * {@link android.speech.RecognitionService}. This is the API that keyboards
 * (Microsoft SwiftKey, Gboard, …) use through {@link SpeechRecognizer} to find
 * and drive an on-device recognizer.
 *
 * <p>Because the service is declared in the manifest, it is discoverable at all
 * times — even when the app process is not running or has been force-stopped by
 * the OS — so {@code SpeechRecognizer.isRecognitionAvailable()} stays true and
 * keyboards no longer report that "Google Speech Services aren't installed".
 *
 * <p>The heavy lifting (capture, silence endpointing, model inference) happens in
 * native code ({@code src/recog_service.rs}); this class only bridges the
 * {@link RecognitionService.Callback} to it.
 */
public class VoiceRecognitionService extends RecognitionService {

    private static final String TAG = "OfflineVoiceInput";
    /** Rate the model runs at, and the assumed rate when a caller sends audio without saying. */
    private static final int SAMPLE_RATE_HZ = 16000;

    static {
        try {
            System.loadLibrary("c++_shared");
            System.loadLibrary("android_transcribe_app");
        } catch (UnsatisfiedLinkError e) {
            Log.e(TAG, "Failed to load native libraries", e);
        }
    }

    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    /** The session in progress, or null. Touched on the main thread only. */
    private Session session;

    @Override
    public void onCreate() {
        super.onCreate();
        try {
            initNative(this);
        } catch (Throwable t) {
            Log.e(TAG, "initNative failed", t);
        }
    }

    @Override
    protected void onStartListening(Intent recognizerIntent, Callback callback) {
        if (session != null) session.end();
        logRequest(recognizerIntent);
        session = new Session(callback, isSegmentedSession(recognizerIntent),
                recognizerIntent.getBooleanExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, false));

        ParcelFileDescriptor callerAudio = callerAudioSource(recognizerIntent);
        if (callerAudio != null) {
            startListeningFromCallerAudio(recognizerIntent, callback, callerAudio);
            return;
        }

        if (checkSelfPermission(android.Manifest.permission.RECORD_AUDIO)
                != PackageManager.PERMISSION_GRANTED) {
            Log.w(TAG, "RECORD_AUDIO not granted — open the app to grant it");
            session.onError(SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS);
            return;
        }

        if (!ModelStore.hasAnyModel(this)) {
            Log.w(TAG, "No speech model installed — open the app to add one");
            // "Supported, but not downloaded yet"; older callers only know
            // the generic server error.
            session.onError(Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
                    ? SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE
                    : SpeechRecognizer.ERROR_SERVER);
            return;
        }

        try {
            startListening(session);
        } catch (Throwable t) {
            Log.e(TAG, "startListening failed", t);
            session.onError(SpeechRecognizer.ERROR_CLIENT);
        }
    }

    /**
     * Transcribes audio the caller captured itself, read from
     * {@link RecognizerIntent#EXTRA_AUDIO_SOURCE}, instead of opening the microphone here.
     * Callers such as Layla record with the microphone they already hold and stream PCM through
     * a pipe; if this service ignored the descriptor and opened its own microphone, the caller
     * would never get its audio read and the session would end without a result.
     *
     * <p>The caller owns the endpoint on this path: the utterance ends when it closes the
     * descriptor or calls {@code stopListening}, never on a pause.
     *
     * <p>Ported from notune/android_transcribe_app PR #105 (Datawav) onto the Session design.
     */
    private void startListeningFromCallerAudio(
            Intent recognizerIntent, Callback callback, ParcelFileDescriptor callerAudio) {
        attributeSessionToCaller(callback);

        if (!ModelStore.hasAnyModel(this)) {
            Log.w(TAG, "No speech model installed — open the app to add one");
            closeQuietly(callerAudio);
            session.onError(Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
                    ? SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE
                    : SpeechRecognizer.ERROR_SERVER);
            return;
        }

        int fd;
        try {
            fd = callerAudio.detachFd();
        } catch (Throwable t) {
            Log.e(TAG, "audio source descriptor unusable", t);
            closeQuietly(callerAudio);
            session.onError(SpeechRecognizer.ERROR_AUDIO);
            return;
        }

        try {
            startListeningFromAudioSource(
                    session,
                    fd,
                    recognizerIntent.getIntExtra(
                            RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, SAMPLE_RATE_HZ),
                    recognizerIntent.getIntExtra(
                            RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1),
                    recognizerIntent.getIntExtra(
                            RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING,
                            AudioFormat.ENCODING_PCM_16BIT),
                    isSegmentedSession(recognizerIntent));
        } catch (Throwable t) {
            Log.e(TAG, "startListeningFromAudioSource failed", t);
            session.onError(SpeechRecognizer.ERROR_CLIENT);
        }
    }

    private static boolean isSegmentedSession(Intent recognizerIntent) {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU
                && recognizerIntent.hasExtra(RecognizerIntent.EXTRA_SEGMENTED_SESSION);
    }

    /** Logs what the caller asked for, so incompatible requests can be diagnosed from logcat. */
    private static void logRequest(Intent recognizerIntent) {
        Bundle extras = recognizerIntent.getExtras();
        StringBuilder sb = new StringBuilder("startListening extras:");
        if (extras != null) {
            for (String key : extras.keySet()) {
                Object value = extras.get(key);
                sb.append(' ').append(key).append('=');
                sb.append(value instanceof ParcelFileDescriptor ? "<fd>" : String.valueOf(value));
            }
        }
        Log.i(TAG, sb.toString());
    }

    private static void closeQuietly(ParcelFileDescriptor pfd) {
        try {
            pfd.close();
        } catch (Throwable ignored) {
        }
    }

    @SuppressWarnings("deprecation")
    private ParcelFileDescriptor callerAudioSource(Intent recognizerIntent) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                return recognizerIntent.getParcelableExtra(
                        RecognizerIntent.EXTRA_AUDIO_SOURCE, ParcelFileDescriptor.class);
            }
            return recognizerIntent.getParcelableExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE);
        } catch (Throwable t) {
            Log.w(TAG, "audio source extra unreadable", t);
            return null;
        }
    }

    /**
     * Declares that this session's sensitive data is attributed to the caller.
     *
     * <p>{@code RecognitionService} treats the creation of a caller attribution context as the
     * service taking over blame, and skips its own RECORD_AUDIO proxy note for the session. On
     * this path the caller opened the microphone and the audio arrives as a descriptor it owns.
     */
    private void attributeSessionToCaller(Callback callback) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return;
        try {
            createContext(
                    new ContextParams.Builder()
                            .setNextAttributionSource(callback.getCallingAttributionSource())
                            .build());
        } catch (Throwable t) {
            Log.w(TAG, "caller attribution refused", t);
        }
    }

    @Override
    protected void onStopListening(Callback callback) {
        try {
            stopListening();
        } catch (Throwable t) {
            Log.e(TAG, "stopListening failed", t);
        }
    }

    @Override
    protected void onCancel(Callback callback) {
        if (session != null) {
            session.end();
            session = null;
        }
        try {
            cancelNative();
        } catch (Throwable t) {
            Log.e(TAG, "cancel failed", t);
        }
    }

    @Override
    public void onDestroy() {
        if (session != null) session.end();
        try {
            destroyNative();
        } catch (Throwable t) {
            Log.e(TAG, "destroyNative failed", t);
        }
        super.onDestroy();
    }

    /** Invoked by the shared engine loader during model warm-up; UI-less here. */
    public void onStatusUpdate(String status) {
        Log.d(TAG, "engine: " + status);
    }

    private interface Call {
        void run(Callback cb) throws RemoteException;
    }

    /**
     * One recognition session. Native code reports to it (from any thread);
     * it forwards to its own Callback on the main thread until the session
     * ends. Clients often cancel and restart while a transcription is still
     * running, and the late result of the cancelled session must not reach
     * the new one (it would replace what the user just said).
     */
    final class Session {
        private Callback callback;
        /**
         * The caller asked for a segmented session (RecognizerIntent.EXTRA_SEGMENTED_SESSION,
         * API 33+). Such callers listen for onSegmentResults/onEndOfSegmentedSession and do
         * not expect onResults, so results must be delivered that way.
         */
        private final boolean segmented;
        /**
         * The caller asked for partial results. The engine transcribes in one pass, so the
         * final text is also reported as the last partial result before the final callback;
         * clients that build their input from partials then see the text too.
         */
        private final boolean partials;

        Session(Callback callback, boolean segmented, boolean partials) {
            this.callback = callback;
            this.segmented = segmented;
            this.partials = partials;
        }

        /** Main thread only. */
        void end() {
            callback = null;
        }

        private void post(Call call, boolean last) {
            mainHandler.post(() -> {
                Callback cb = callback;
                if (cb == null) return;
                if (last) {
                    end();
                    if (session == this) session = null;
                }
                try {
                    call.run(cb);
                } catch (RemoteException ignored) {
                }
            });
        }

        // --- Called from native code (any thread) ---------------------------

        public void onReadyForSpeech() {
            post(cb -> cb.readyForSpeech(new Bundle()), false);
        }

        public void onBeginningOfSpeech() {
            post(Callback::beginningOfSpeech, false);
        }

        public void onRmsChanged(float rmsdB) {
            post(cb -> cb.rmsChanged(rmsdB), false);
        }

        public void onEndOfSpeech() {
            post(Callback::endOfSpeech, false);
        }

        public void onResults(String text) {
            post(cb -> {
                Bundle bundle = resultBundle(text);
                if (partials) {
                    Bundle partial = new Bundle();
                    partial.putStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION,
                            bundle.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION));
                    cb.partialResults(partial);
                }
                if (segmented && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    cb.segmentResults(bundle);
                    cb.endOfSegmentedSession();
                } else {
                    cb.results(bundle);
                }
            }, true);
        }

        /** One utterance of a segmented session; the session stays open. */
        public void onSegmentResults(String text) {
            post(cb -> {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return;
                cb.segmentResults(resultBundle(text));
            }, false);
        }

        public void onEndOfSegmentedSession() {
            post(cb -> {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return;
                cb.endOfSegmentedSession();
            }, true);
        }

        public void onError(int errorCode) {
            post(cb -> cb.error(errorCode), true);
        }

        private Bundle resultBundle(String text) {
            ArrayList<String> hypotheses = new ArrayList<>();
            hypotheses.add(text);
            Bundle bundle = new Bundle();
            bundle.putStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION, hypotheses);
            // Some clients drop results without a score per hypothesis.
            bundle.putFloatArray(SpeechRecognizer.CONFIDENCE_SCORES, new float[]{1.0f});
            return bundle;
        }

        /** Engine loading progress while finishing; UI-less here. */
        public void onStatusUpdate(String status) {
            Log.d(TAG, "engine: " + status);
        }
    }

    // --- Native methods (implemented in src/recog_service.rs) ----------------

    private native void initNative(VoiceRecognitionService service);
    private native void startListening(Session session);
    private native void startListeningFromAudioSource(
            Session session, int fd, int sampleRate, int channelCount, int encoding,
            boolean segmented);
    private native void stopListening();
    private native void cancelNative();
    private native void destroyNative();
}
