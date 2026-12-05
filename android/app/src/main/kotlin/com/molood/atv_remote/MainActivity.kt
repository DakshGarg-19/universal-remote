package com.molood.atv_remote

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.ConsumerIrManager
import android.os.Build
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val irChannelName = "com.molood.atv_remote/ir"
    private val speechChannelName = "com.molood.atv_remote/speech"
    private var speechChannel: MethodChannel? = null
    private var speechRecognizer: SpeechRecognizer? = null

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
