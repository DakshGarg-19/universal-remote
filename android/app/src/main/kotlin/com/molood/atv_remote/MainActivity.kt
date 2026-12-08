package com.molood.atv_remote

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.ConsumerIrManager
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.view.HapticFeedbackConstants
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.abs
import kotlin.math.max

class MainActivity : FlutterActivity() {
    private val irChannelName = "com.molood.atv_remote/ir"
    private val speechChannelName = "com.molood.atv_remote/speech"
    private val hapticsChannelName = "com.molood.atv_remote/haptics"
    private val audioMethodChannelName = "com.molood.atv_remote/audio_capture"
    private val audioStreamChannelName = "com.molood.atv_remote/audio_capture_stream"
    private val audioPermRequestCode = 4102

    private val mainHandler = Handler(Looper.getMainLooper())
    private var speechChannel: MethodChannel? = null
    private var speechRecognizer: SpeechRecognizer? = null

    private var audioEventSink: EventChannel.EventSink? = null
    private var pendingAudioPermResult: MethodChannel.Result? = null
    private val audioLock = Any()
    private val audioRunning = AtomicBoolean(false)
    private var activeAudioRecord: AudioRecord? = null
    private var activeAudioThread: Thread? = null
    @Volatile private var audioCaptureGen = 0
    @Volatile private var audioChunksCaptured = 0
    @Volatile private var audioTotalBytes = 0
    @Volatile private var audioNonZeroChunks = 0
    @Volatile private var audioMaxPeak = 0
    @Volatile private var audioActualSampleRate = 8000
    @Volatile private var audioDecimated = false
    @Volatile private var audioLastError: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, irChannelName)
            .setMethodCallHandler { call, result ->
                val ir = getSystemService(Context.CONSUMER_IR_SERVICE)
                        as? ConsumerIrManager
                when (call.method) {
                    "hasIrEmitter" -> result.success(ir?.hasIrEmitter() == true)
                    "transmitNec" -> {
                        if (ir == null || !ir.hasIrEmitter()) {
                            result.success(false); return@setMethodCallHandler
                        }
                        val address = call.argument<Int>("address") ?: 0
                        val command = call.argument<Int>("command") ?: 0
                        val carrier = call.argument<Int>("carrier") ?: 38000
                        try {
                            ir.transmit(carrier, necPattern(address, command))
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("IR_ERROR", e.message, null)
                        }
                    }
                    // Arbitrary IR burst pattern (microseconds, alternating
                    // mark/space) — used for air conditioners and other devices
                    // whose codes aren't simple NEC address/command pairs.
                    "transmitRaw" -> {
                        if (ir == null || !ir.hasIrEmitter()) {
                            result.success(false); return@setMethodCallHandler
                        }
                        val pattern = call.argument<List<Int>>("pattern")
                        val carrier = call.argument<Int>("carrier") ?: 38000
                        if (pattern == null || pattern.isEmpty()) {
                            result.error("IR_ERROR", "empty pattern", null)
                            return@setMethodCallHandler
                        }
                        try {
                            ir.transmit(carrier, pattern.toIntArray())
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("IR_ERROR", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        speechChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            speechChannelName
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "isOnDeviceAvailable" -> result.success(isOnDeviceSpeechReady())
                    "startDictation" -> startOnDeviceDictation(result)
                    "stopDictation" -> {
                        speechRecognizer?.stopListening()
                        result.success(null)
                    }
                    "cancelDictation" -> {
                        destroySpeechRecognizer()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, hapticsChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "perform" -> {
                        val kind = call.argument<String>("kind") ?: "tap"
                        result.success(performSubtleHaptic(kind))
                    }
                    "testVibrate" -> {
                        val usage = call.argument<String>("usage") ?: "physical_emulation"
                        val mode = call.argument<String>("mode") ?: "auto"
                        result.success(performDiagnosticVibrate(usage, mode))
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, audioStreamChannelName)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    audioEventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    audioEventSink = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, audioMethodChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasPermission" -> {
                        val granted = ContextCompat.checkSelfPermission(
                            this,
                            Manifest.permission.RECORD_AUDIO
                        ) == PackageManager.PERMISSION_GRANTED
                        result.success(granted)
                    }
                    "requestPermission" -> {
                        val granted = ContextCompat.checkSelfPermission(
                            this,
                            Manifest.permission.RECORD_AUDIO
                        ) == PackageManager.PERMISSION_GRANTED
                        if (granted) {
                            result.success(true)
                        } else {
                            pendingAudioPermResult = result
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.RECORD_AUDIO),
                                audioPermRequestCode
                            )
                        }
                    }
                    "start" -> {
                        val sr = call.argument<Int>("sampleRate") ?: 8000
                        val info = startNativeAudioCapture(sr)
                        if (info["ok"] == true) {
                            result.success(info)
                        } else {
                            result.error(
                                "AUDIO_START_FAILED",
                                info["error"]?.toString() ?: "AudioRecord start failed",
                                info
                            )
                        }
                    }
                    "stop" -> {
                        result.success(stopNativeAudioCapture())
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        if (requestCode == audioPermRequestCode) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingAudioPermResult?.success(granted)
            pendingAudioPermResult = null
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    private fun startNativeAudioCapture(requestedSampleRate: Int): Map<String, Any?> {
        stopNativeAudioCapture()
        val granted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.RECORD_AUDIO
        ) == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            return mapOf("ok" to false, "error" to "RECORD_AUDIO permission not granted")
        }

        synchronized(audioLock) {
            val gen = ++audioCaptureGen
            audioChunksCaptured = 0
            audioTotalBytes = 0
            audioNonZeroChunks = 0
            audioMaxPeak = 0
            audioLastError = null

            val sources = listOf(
                Pair(MediaRecorder.AudioSource.VOICE_RECOGNITION, "VOICE_RECOGNITION"),
                Pair(MediaRecorder.AudioSource.MIC, "MIC")
            )
            val rates = if (requestedSampleRate == 8000) {
                listOf(8000, 16000)
            } else {
                listOf(requestedSampleRate)
            }

            var chosenRecord: AudioRecord? = null
            var chosenSourceName = "NONE"
            var chosenRate = requestedSampleRate
            var chosenMinBuf = 0
            var chosenBufSize = 0
            var lastInitErr: String? = null

            outer@ for ((srcId, srcName) in sources) {
                for (sr in rates) {
                    val minBuf = AudioRecord.getMinBufferSize(
                        sr,
                        AudioFormat.CHANNEL_IN_MONO,
                        AudioFormat.ENCODING_PCM_16BIT
                    )
                    if (minBuf <= 0) {
                        lastInitErr = "getMinBufferSize($sr)=$minBuf"
                        continue
                    }
                    val bufSize = max(minBuf * 2, 4096)
                    try {
                        val rec = AudioRecord(
                            srcId,
                            sr,
                            AudioFormat.CHANNEL_IN_MONO,
                            AudioFormat.ENCODING_PCM_16BIT,
                            bufSize
                        )
                        if (rec.state == AudioRecord.STATE_INITIALIZED) {
                            chosenRecord = rec
                            chosenSourceName = srcName
                            chosenRate = sr
                            chosenMinBuf = minBuf
                            chosenBufSize = bufSize
                            break@outer
                        }
                        lastInitErr = "AudioRecord.state=${rec.state} at $srcName/$sr"
                        rec.release()
                    } catch (e: Exception) {
                        lastInitErr = "${e.javaClass.simpleName}: ${e.message}"
                    }
                }
            }

            val record = chosenRecord ?: return mapOf(
                "ok" to false,
                "error" to (lastInitErr ?: "Unable to initialize AudioRecord")
            )

            try {
                record.startRecording()
                if (record.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                    val state = record.recordingState
                    record.release()
                    return mapOf(
                        "ok" to false,
                        "error" to "startRecording failed: recordingState=$state"
                    )
                }
            } catch (e: Exception) {
                try { record.release() } catch (_: Exception) {}
                return mapOf("ok" to false, "error" to (e.message ?: "startRecording exception"))
            }

            val decimate = chosenRate == 16000 && requestedSampleRate == 8000
            audioActualSampleRate = chosenRate
            audioDecimated = decimate
            activeAudioRecord = record
            audioRunning.set(true)

            val readShorts = ShortArray(chosenBufSize / 2)
            val thread = Thread {
                try {
                    while (audioRunning.get() && audioCaptureGen == gen) {
                        val n = record.read(readShorts, 0, readShorts.size)
                        if (n < 0) {
                            val errMsg = "AudioRecord.read error ($n)"
                            audioLastError = errMsg
                            audioRunning.set(false)
                            mainHandler.post {
                                if (audioCaptureGen == gen) {
                                    audioEventSink?.error("AUDIO_READ", errMsg, null)
                                }
                            }
                            break
                        }
                        if (n == 0) continue

                        var peak = 0
                        for (i in 0 until n) {
                            val v = abs(readShorts[i].toInt())
                            if (v > peak) peak = v
                        }
                        if (peak > audioMaxPeak) audioMaxPeak = peak

                        val step = if (decimate) 2 else 1
                        val outSamples = n / step
                        if (outSamples <= 0) continue
                        val out = ByteArray(outSamples * 2)
                        var oi = 0
                        var si = 0
                        while (si < n && oi + 1 < out.size) {
                            val s = readShorts[si].toInt()
                            out[oi++] = (s and 0xFF).toByte()
                            out[oi++] = ((s ushr 8) and 0xFF).toByte()
                            si += step
                        }

                        audioChunksCaptured++
                        audioTotalBytes += out.size
                        if (peak >= 120) audioNonZeroChunks++

                        mainHandler.post {
                            if (audioCaptureGen == gen && audioRunning.get()) {
                                audioEventSink?.success(out)
                            }
                        }
                    }
                } catch (e: Exception) {
                    val errMsg = e.message ?: "Audio capture thread exception"
                    audioLastError = errMsg
                    audioRunning.set(false)
                    mainHandler.post {
                        if (audioCaptureGen == gen) {
                            audioEventSink?.error("AUDIO_THREAD", errMsg, null)
                        }
                    }
                }
            }.apply {
                name = "NeonAudioCapture-$gen"
                isDaemon = true
                start()
            }
            activeAudioThread = thread

            return mapOf(
                "ok" to true,
                "audioSource" to chosenSourceName,
                "requestedSampleRate" to requestedSampleRate,
                "actualSampleRate" to chosenRate,
                "decimated" to decimate,
                "minBufferSize" to chosenMinBuf,
                "bufferSize" to chosenBufSize,
                "initState" to record.state,
                "recordingState" to record.recordingState
            )
        }
    }

    private fun stopNativeAudioCapture(): Map<String, Any?> {
        synchronized(audioLock) {
            audioCaptureGen++
            audioRunning.set(false)
            val rec = activeAudioRecord
            val thr = activeAudioThread
            activeAudioRecord = null
            activeAudioThread = null
            if (rec != null) {
                try {
                    if (rec.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                        rec.stop()
                    }
                } catch (_: Exception) {}
            }
            if (thr != null) {
                try { thr.join(500) } catch (_: Exception) {}
            }
            if (rec != null) {
                try { rec.release() } catch (_: Exception) {}
            }
            return mapOf(
                "chunksCaptured" to audioChunksCaptured,
                "totalBytes" to audioTotalBytes,
                "nonZeroChunks" to audioNonZeroChunks,
                "maxPeak" to audioMaxPeak,
                "actualSampleRate" to audioActualSampleRate,
                "decimated" to audioDecimated,
                "error" to audioLastError
            )
        }
    }

    private fun systemHapticsEnabled(): Boolean {
        return try {
            Settings.System.getInt(
                contentResolver,
                Settings.System.HAPTIC_FEEDBACK_ENABLED,
                1
            ) != 0
        } catch (_: Exception) {
            true
        }
    }

    private fun isPowerSaveMode(): Boolean {
        return (getSystemService(Context.POWER_SERVICE) as? PowerManager)
            ?.isPowerSaveMode == true
    }

    private fun masterVibrationEnabled(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return try {
            Settings.System.getInt(contentResolver, "vibrate_on", 1) != 0
        } catch (_: Exception) {
            true
        }
    }

    @Suppress("DEPRECATION")
    private fun activeVibrator(): Vibrator? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)
                ?.defaultVibrator
        } else {
            getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
    }

    private fun effectSupportLabel(vibrator: Vibrator?, effectId: Int): String {
        if (vibrator == null) return "NO_VIBRATOR"
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return "N/A_PRE_R"
        return when (vibrator.areAllEffectsSupported(effectId)) {
            Vibrator.VIBRATION_EFFECT_SUPPORT_YES -> "YES"
            Vibrator.VIBRATION_EFFECT_SUPPORT_NO -> "NO"
            else -> "UNKNOWN"
        }
    }

    private fun primitiveSupported(vibrator: Vibrator?, primitiveId: Int): Boolean {
        if (vibrator == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            return false
        }
        return try {
            vibrator.areAllPrimitivesSupported(primitiveId)
        } catch (_: Exception) {
            false
        }
    }

    @Suppress("DEPRECATION")
    private fun vibrateWithUsage(
        vibrator: Vibrator,
        effect: VibrationEffect,
        usage: String,
        osTouch: Boolean
    ): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val attrUsage = when (usage) {
                "physical_emulation" -> VibrationAttributes.USAGE_PHYSICAL_EMULATION
                "touch" -> VibrationAttributes.USAGE_TOUCH
                "media" -> VibrationAttributes.USAGE_MEDIA
                else -> null
            }
            if (attrUsage != null) {
                try {
                    val attrs = VibrationAttributes.Builder()
                        .setUsage(attrUsage)
                        .build()
                    vibrator.vibrate(effect, attrs)
                    return when (usage) {
                        "physical_emulation" -> "USAGE_PHYSICAL_EMULATION"
                        "touch" -> "USAGE_TOUCH"
                        "media" -> "USAGE_MEDIA"
                        else -> "DEFAULT_ATTRS"
                    }
                } catch (_: Exception) {
                    vibrator.vibrate(effect)
                    return "DEFAULT_ATTRS_FALLBACK"
                }
            }
            vibrator.vibrate(effect)
            return "DEFAULT_ATTRS"
        }

        if (usage == "media") {
            val audioAttrs = AudioAttributes.Builder()
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .build()
            vibrator.vibrate(effect, audioAttrs)
            return "AUDIO_MEDIA"
        }

        if (usage == "touch" || (usage == "physical_emulation" && osTouch)) {
            val audioAttrs = AudioAttributes.Builder()
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                .build()
            vibrator.vibrate(effect, audioAttrs)
            return "AUDIO_SONIFICATION"
        }

        vibrator.vibrate(effect)
        return "DEFAULT_ATTRS"
    }

    @Suppress("DEPRECATION")
    private fun executeOneShotVibrate(
        vibrator: Vibrator,
        ms: Long,
        lraAmplitude: Int,
        hasAmp: Boolean,
        usage: String,
        osTouch: Boolean
    ): Triple<String, Int, String> {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val amp = if (hasAmp) lraAmplitude else VibrationEffect.DEFAULT_AMPLITUDE
            val effect = VibrationEffect.createOneShot(ms, amp)
            val usageUsed = vibrateWithUsage(vibrator, effect, usage, osTouch)
            val methodLabel = if (hasAmp) {
                "oneshot_lra_${ms}ms_a$amp"
            } else {
                "oneshot_erm_${ms}ms"
            }
            return Triple(methodLabel, amp, usageUsed)
        }
        vibrator.vibrate(ms)
        return Triple("legacy_${ms}ms", 0, "LEGACY")
    }

    private fun performSubtleHaptic(kind: String): Map<String, Any?> {
        val vibrator = activeVibrator()
        val hasVibrator = vibrator?.hasVibrator() == true
        val hasAmp = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            vibrator?.hasAmplitudeControl() == true
        val osTouch = systemHapticsEnabled()
        val vibrateOn = masterVibrationEnabled()
        val powerSave = isPowerSaveMode()
        val primClick = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            primitiveSupported(vibrator, VibrationEffect.Composition.PRIMITIVE_CLICK)
        } else false
        val support = effectSupportLabel(
            vibrator,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) VibrationEffect.EFFECT_CLICK else 0
        )

        val isPowerOrHeavy = kind == "power" || kind == "heavy"
        val isConfirm = kind == "confirm"

        var method = "none"
        var usageUsed = "none"
        var durationMs = 0L
        var amplitude = 0
        var executed = false
        var errMsg: String? = null

        if (vibrator != null && hasVibrator) {
            try {
                // Reuse the physically verified Media diagnostic one-shot path
                // so remote clicks are reliably felt across devices regardless
                // of OS touch-haptic settings.
                val ms = when {
                    isPowerOrHeavy -> if (hasAmp) 60L else 68L
                    isConfirm -> if (hasAmp) 52L else 60L
                    else -> if (hasAmp) 45L else 50L
                }
                val lraAmp = if (isPowerOrHeavy || isConfirm) 255 else 240
                val (m, amp, u) = executeOneShotVibrate(
                    vibrator = vibrator,
                    ms = ms,
                    lraAmplitude = lraAmp,
                    hasAmp = hasAmp,
                    usage = "media",
                    osTouch = osTouch
                )
                method = m
                durationMs = ms
                amplitude = amp
                usageUsed = u
                executed = true
            } catch (e: Exception) {
                errMsg = "${e.javaClass.simpleName}: ${e.message}"
            }
        }

        if (!executed) {
            try {
                val ok = window?.decorView?.performHapticFeedback(
                    HapticFeedbackConstants.KEYBOARD_TAP
                ) == true
                if (ok) {
                    executed = true
                    method = "view_fallback"
                    usageUsed = "VIEW_HAPTIC"
                }
            } catch (e: Exception) {
                errMsg = errMsg ?: "${e.javaClass.simpleName}: ${e.message}"
            }
        }

        return mapOf(
            "executed" to executed,
            "method" to method,
            "usage" to usageUsed,
            "durationMs" to durationMs,
            "amplitude" to amplitude,
            "hasVibrator" to hasVibrator,
            "hasAmplitudeControl" to hasAmp,
            "systemTouchHaptics" to osTouch,
            "masterVibrateOn" to vibrateOn,
            "powerSaveMode" to powerSave,
            "primitiveClickSupported" to primClick,
            "effectSupported" to support,
            "sdkInt" to Build.VERSION.SDK_INT,
            "error" to errMsg
        )
    }

    private fun performDiagnosticVibrate(usage: String, mode: String): Map<String, Any?> {
        val vibrator = activeVibrator()
        val hasVibrator = vibrator?.hasVibrator() == true
        val hasAmp = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            vibrator?.hasAmplitudeControl() == true
        val osTouch = systemHapticsEnabled()
        val vibrateOn = masterVibrationEnabled()
        val powerSave = isPowerSaveMode()
        val primClick = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            primitiveSupported(vibrator, VibrationEffect.Composition.PRIMITIVE_CLICK)
        } else false
        val support = effectSupportLabel(
            vibrator,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) VibrationEffect.EFFECT_CLICK else 0
        )

        var method = "none"
        var usageUsed = "none"
        var durationMs = 0L
        var amplitude = 0
        var executed = false
        var errMsg: String? = null

        if (vibrator != null && hasVibrator) {
            try {
                if (mode == "primitive" &&
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
                    primClick
                ) {
                    val effect = VibrationEffect.startComposition()
                        .addPrimitive(VibrationEffect.Composition.PRIMITIVE_CLICK, 1.0f)
                        .compose()
                    usageUsed = vibrateWithUsage(vibrator, effect, usage, osTouch)
                    method = "diagnostic_primitive_click"
                    amplitude = 255
                    executed = true
                } else if (mode == "predefined" &&
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
                ) {
                    val effect = VibrationEffect.createPredefined(VibrationEffect.EFFECT_CLICK)
                    usageUsed = vibrateWithUsage(vibrator, effect, usage, osTouch)
                    method = "diagnostic_predefined_click"
                    executed = true
                } else {
                    val ms = if (hasAmp) 45L else 50L
                    val (m, amp, u) = executeOneShotVibrate(
                        vibrator = vibrator,
                        ms = ms,
                        lraAmplitude = 240,
                        hasAmp = hasAmp,
                        usage = usage,
                        osTouch = osTouch
                    )
                    method = "diagnostic_$m"
                    durationMs = ms
                    amplitude = amp
                    usageUsed = u
                    executed = true
                }
            } catch (e: Exception) {
                errMsg = "${e.javaClass.simpleName}: ${e.message}"
            }
        }

        return mapOf(
            "executed" to executed,
            "method" to method,
            "usage" to usageUsed,
            "durationMs" to durationMs,
            "amplitude" to amplitude,
            "hasVibrator" to hasVibrator,
            "hasAmplitudeControl" to hasAmp,
            "systemTouchHaptics" to osTouch,
            "masterVibrateOn" to vibrateOn,
            "powerSaveMode" to powerSave,
            "primitiveClickSupported" to primClick,
            "effectSupported" to support,
            "sdkInt" to Build.VERSION.SDK_INT,
            "error" to errMsg
        )
    }

    private fun isOnDeviceSpeechReady(): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            SpeechRecognizer.isOnDeviceRecognitionAvailable(this)
    }

    private fun startOnDeviceDictation(result: MethodChannel.Result) {
        if (!isOnDeviceSpeechReady()) {
            result.error(
                "UNAVAILABLE",
                "On-device speech recognition is unavailable on this phone.",
                null
            )
            return
        }
        val granted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.RECORD_AUDIO
        ) == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            result.error("PERMISSION_DENIED", "Microphone permission denied.", null)
            return
        }
        destroySpeechRecognizer()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            result.error("UNAVAILABLE", "Requires Android 12 or newer.", null)
            return
        }
        try {
            val recognizer = SpeechRecognizer.createOnDeviceSpeechRecognizer(this)
            speechRecognizer = recognizer
            recognizer.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {
                    speechChannel?.invokeMethod("onReady", null)
                }

                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {}

                override fun onError(error: Int) {
                    val msg = when (error) {
                        SpeechRecognizer.ERROR_NO_MATCH -> "No speech detected."
                        SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "Speech timed out."
                        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS ->
                            "Microphone permission required."
                        SpeechRecognizer.ERROR_AUDIO -> "Audio capture error."
                        SpeechRecognizer.ERROR_RECOGNIZER_BUSY ->
                            "Speech recognizer busy."
                        else -> "On-device recognition error ($error)."
                    }
                    speechChannel?.invokeMethod("onError", msg)
                    speechChannel?.invokeMethod("onEnd", null)
                    destroySpeechRecognizer()
                }

                override fun onResults(results: Bundle?) {
                    val matches = results
                        ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                    val text = matches?.firstOrNull()?.trim() ?: ""
                    speechChannel?.invokeMethod("onFinalResult", text)
                    speechChannel?.invokeMethod("onEnd", null)
                    destroySpeechRecognizer()
                }

                override fun onPartialResults(partialResults: Bundle?) {
                    val matches = partialResults
                        ?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                    val text = matches?.firstOrNull()?.trim() ?: ""
                    if (text.isNotEmpty()) {
                        speechChannel?.invokeMethod("onPartialResult", text)
                    }
                }

                override fun onEvent(eventType: Int, params: Bundle?) {}
            })

            val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(
                    RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                    RecognizerIntent.LANGUAGE_MODEL_FREE_FORM
                )
                putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                putExtra(RecognizerIntent.EXTRA_CALLING_PACKAGE, packageName)
            }
            recognizer.startListening(intent)
            result.success(true)
        } catch (e: Exception) {
            destroySpeechRecognizer()
            result.error("UNAVAILABLE", e.message ?: "Speech init failed.", null)
        }
    }

    private fun destroySpeechRecognizer() {
        try {
            speechRecognizer?.cancel()
            speechRecognizer?.destroy()
        } catch (_: Exception) {
        } finally {
            speechRecognizer = null
        }
    }

    override fun onDestroy() {
        stopNativeAudioCapture()
        destroySpeechRecognizer()
        super.onDestroy()
    }

    // Builds an NEC IR burst pattern (microseconds) for the given 8-bit
    // address + command. NEC sends address, ~address, command, ~command LSB
    // first, framed by a 9ms/4.5ms leader and a final stop bit.
    private fun necPattern(address: Int, command: Int): IntArray {
        val pulses = ArrayList<Int>()
        pulses.add(9000); pulses.add(4500) // leader
        fun byteBits(b: Int) {
            for (i in 0 until 8) {
                pulses.add(560) // mark
                pulses.add(if ((b shr i) and 1 == 1) 1690 else 560) // space
            }
        }
        byteBits(address)
        byteBits(address.inv() and 0xFF)
        byteBits(command)
        byteBits(command.inv() and 0xFF)
        pulses.add(560) // stop bit
        return pulses.toIntArray()
    }
}
