package com.longu.ll

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.speech.RecognizerIntent
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** User-initiated system recognition and installed offline Chinese TTS only. */
internal class VoiceBridge(private val activity: Activity, messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())
    private val methods = MethodChannel(messenger, "com.longu.ll/voice")
    private val events = EventChannel(messenger, "com.longu.ll/voice/events")
    private var sink: EventChannel.EventSink? = null
    private var destroyed = false
    private var recognition: Recognition? = null
    private var tts: TextToSpeech? = null
    private val audio by lazy { activity.getSystemService(Context.AUDIO_SERVICE) as AudioManager }
    private var previousMode: Int? = null
    private var previousSpeaker = false
    private var initState = InitState.NEW
    private var pendingSpeech: PendingSpeech? = null
    private var utterance: Utterance? = null
    private var generation = 0L
    private val initTimeout = Runnable { finishInitialization(false) }
    private var waitingForSink = false
    private val sinkTimeout = Runnable {
        waitingForSink = false
        failPending("tts_unavailable", "朗读事件通道未连接，请重试")
    }

    private enum class InitState { NEW, INITIALIZING, READY, FAILED }
    private data class Recognition(val requestCode: Int, val result: MethodChannel.Result)
    private data class PendingSpeech(val speech: VoiceRules.Speech, val result: MethodChannel.Result)
    private data class Utterance(val token: String, val id: String, var started: Boolean = false)

    init {
        methods.setMethodCallHandler(::handle)
        events.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, eventSink: EventChannel.EventSink) {
                if (!destroyed) {
                    sink = eventSink
                    if (initState == InitState.READY) startPendingSpeech()
                }
            }
            override fun onCancel(arguments: Any?) { sink = null }
        })
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (destroyed) {
            result.error("voice_destroyed", "语音页面已关闭", null)
            return
        }
        when (call.method) {
            "getCapabilities" -> {
                ensureTts()
                // Recheck installed voices on every request, including after asynchronous init.
                result.success(mapOf("recognitionAvailable" to recognitionAvailable(),
                    "ttsAvailable" to (initState == InitState.READY && offlineVoice() != null)))
            }
            "recognize" -> recognize(result)
            "cancelRecognition" -> { cancelRecognition(); result.success(null) }
            "setCallOutput" -> {
                val speaker = call.argument<Boolean>("speaker")
                result.success(speaker != null && setCallOutput(speaker))
            }
            "releaseCallOutput" -> { releaseCallOutput(); result.success(null) }
            "speak" -> speak(call.arguments, result)
            "stop" -> { stop(); result.success(null) }
            else -> result.notImplemented()
        }
    }

    @Suppress("DEPRECATION")
    private fun setCallOutput(speaker: Boolean): Boolean {
        try {
            val mode = audio.mode
            if (mode == AudioManager.MODE_IN_CALL || mode == AudioManager.MODE_RINGTONE ||
                (previousMode == null && mode != AudioManager.MODE_NORMAL)) return false
            val type = if (speaker) AudioDeviceInfo.TYPE_BUILTIN_SPEAKER else AudioDeviceInfo.TYPE_BUILTIN_EARPIECE
            val outputs = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S)
                audio.availableCommunicationDevices else audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).toList()
            val target = outputs.firstOrNull { it.type == type } ?: return false
            if (previousMode == null) {
                previousMode = mode
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) previousSpeaker = audio.isSpeakerphoneOn
                audio.mode = AudioManager.MODE_IN_COMMUNICATION
            }
            val ok = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                audio.setCommunicationDevice(target)
            } else {
                audio.isSpeakerphoneOn = speaker
                audio.isSpeakerphoneOn == speaker
            }
            if (!ok) releaseCallOutput()
            return ok
        } catch (_: RuntimeException) {
            releaseCallOutput()
            return false
        }
    }

    @Suppress("DEPRECATION")
    fun releaseCallOutput() {
        val mode = previousMode ?: return
        previousMode = null
        try {
            // A cellular call may have taken ownership after our route was set.
            if (audio.mode == AudioManager.MODE_IN_COMMUNICATION) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) audio.clearCommunicationDevice()
                else audio.isSpeakerphoneOn = previousSpeaker
            }
        } catch (_: RuntimeException) { }
        try {
            if (audio.mode == AudioManager.MODE_IN_COMMUNICATION) audio.mode = mode
        } catch (_: RuntimeException) { }
    }

    private fun recognitionIntent() = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
        putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
        putExtra(RecognizerIntent.EXTRA_LANGUAGE, "zh-CN")
        // This is a preference, not an offline guarantee; the UI discloses possible networking.
        putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
        putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
    }

    private fun recognitionAvailable(): Boolean = try {
        recognitionIntent().resolveActivity(activity.packageManager) != null
    } catch (_: RuntimeException) { false }

    @Suppress("DEPRECATION")
    private fun recognize(result: MethodChannel.Result) {
        if (recognition != null) {
            result.error("recognition_busy", "正在进行语音输入", null)
            return
        }
        if (!recognitionAvailable()) {
            result.error("recognition_unavailable", "未找到系统语音输入服务", null)
            return
        }
        // Never reuse request codes in this process: cancelled/old Activities cannot satisfy a new call.
        val code = nextRecognitionCode()
        if (code == null) {
            result.error("recognition_unavailable", "语音输入次数过多，请重新打开应用", null)
            return
        }
        recognition = Recognition(code, result)
        try {
            activity.startActivityForResult(recognitionIntent(), code)
        } catch (_: ActivityNotFoundException) {
            recognition = null
            result.error("recognition_unavailable", "未找到系统语音输入服务", null)
        } catch (_: RuntimeException) {
            recognition = null
            result.error("recognition_failed", "无法打开系统语音输入", null)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode !in FIRST_RECOGNITION_CODE..LAST_RECOGNITION_CODE) return false
        val pending = recognition
        if (pending == null || pending.requestCode != requestCode) return true
        recognition = null
        if (resultCode != Activity.RESULT_OK) {
            pending.result.success(null)
        } else {
            try {
                pending.result.success(data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
                    ?.firstOrNull()?.takeIf { it.isNotBlank() })
            } catch (_: RuntimeException) {
                pending.result.error("recognition_failed", "无法读取系统语音输入结果", null)
            }
        }
        return true
    }

    @Suppress("DEPRECATION")
    private fun cancelRecognition() {
        val pending = recognition ?: return
        recognition = null
        pending.result.success(null)
        try { activity.finishActivity(pending.requestCode) } catch (_: RuntimeException) { }
    }

    private fun speak(arguments: Any?, result: MethodChannel.Result) {
        val speech = try {
            VoiceRules.speech(arguments, TextToSpeech.getMaxSpeechInputLength())
        } catch (error: IllegalArgumentException) {
            result.error("invalid_speech", error.message, null)
            return
        }
        stop()
        pendingSpeech = PendingSpeech(speech, result)
        ensureTts()
        when (initState) {
            InitState.READY -> startPendingSpeech()
            InitState.FAILED -> failPending("tts_unavailable", "本机离线中文语音不可用，请先在系统中安装离线中文语音")
            else -> Unit // Initialization completes or times out within ten seconds.
        }
    }

    private fun ensureTts() {
        if (initState != InitState.NEW) return
        initState = InitState.INITIALIZING
        main.postDelayed(initTimeout, 10_000L)
        try {
            tts = TextToSpeech(activity.applicationContext) { status ->
                // Always post: even a synchronous vendor callback must run after tts is assigned.
                main.post { finishInitialization(status == TextToSpeech.SUCCESS) }
            }
        } catch (_: RuntimeException) { finishInitialization(false) }
    }

    private fun finishInitialization(success: Boolean) {
        if (destroyed || initState != InitState.INITIALIZING) return
        main.removeCallbacks(initTimeout)
        initState = if (success && tts != null) InitState.READY else InitState.FAILED
        if (initState == InitState.READY) {
            try {
                val registered = tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(utteranceId: String?) { main.post { started(utteranceId) } }
                    override fun onDone(utteranceId: String?) { main.post { finished(utteranceId, "completed") } }
                    @Suppress("OVERRIDE_DEPRECATION")
                    override fun onError(utteranceId: String?) { main.post { finished(utteranceId, "error") } }
                    override fun onError(utteranceId: String?, errorCode: Int) {
                        main.post { finished(utteranceId, "error") }
                    }
                    override fun onStop(utteranceId: String?, interrupted: Boolean) {
                        main.post { finished(utteranceId, "stopped") }
                    }
                })
                if (registered != TextToSpeech.SUCCESS) initState = InitState.FAILED
            } catch (_: RuntimeException) { initState = InitState.FAILED }
        }
        if (initState == InitState.READY) startPendingSpeech()
        else {
            failPending("tts_unavailable", "本机离线中文语音初始化失败，请检查系统语音设置")
            releaseTts()
        }
    }

    private fun offlineVoice(): Voice? = try {
        val voices = tts?.voices.orEmpty()
        val selected = VoiceRules.chooseVoice(voices.map {
            VoiceRules.InstalledVoice(it.name, it.locale, it.isNetworkConnectionRequired, it.features.orEmpty())
        })
        voices.firstOrNull { it.name == selected?.name }
    } catch (_: RuntimeException) { null }

    private fun startPendingSpeech() {
        val pending = pendingSpeech ?: return
        // Channel messages can cross: do not start an engine that can finish before onListen.
        if (sink == null) {
            if (!waitingForSink) {
                waitingForSink = true
                main.postDelayed(sinkTimeout, 3_000L)
            }
            return
        }
        clearSinkWait()
        val engine = tts
        val voice = offlineVoice()
        if (engine == null || voice == null) {
            failPending("tts_unavailable", "本机已安装的离线中文语音不可用，请检查系统语音设置")
            return
        }
        try {
            val usage = if (previousMode != null) AudioAttributes.USAGE_VOICE_COMMUNICATION else AudioAttributes.USAGE_MEDIA
            val attributes = AudioAttributes.Builder().setUsage(usage)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
            if (engine.setAudioAttributes(attributes) != TextToSpeech.SUCCESS && previousMode != null) {
                failPending("tts_failed", "无法设置语音输出")
                return
            }
            // Never setLanguage/default voice: that could select a network or missing voice.
            if (engine.setVoice(voice) != TextToSpeech.SUCCESS ||
                engine.setSpeechRate(pending.speech.rate) != TextToSpeech.SUCCESS) {
                failPending("tts_unavailable", "无法使用本机离线中文语音")
                return
            }
            val current = Utterance("dragonbone-${++generation}", pending.speech.id)
            utterance = current
            val status = engine.speak(pending.speech.text, TextToSpeech.QUEUE_FLUSH, null, current.token)
            pendingSpeech = null
            if (status == TextToSpeech.SUCCESS) pending.result.success(null)
            else {
                utterance = null
                pending.result.error("tts_failed", "无法开始本机语音朗读", null)
                emit(current.id, "error", "无法开始本机语音朗读")
            }
        } catch (_: RuntimeException) {
            val current = utterance
            utterance = null
            pendingSpeech = null
            pending.result.error("tts_failed", "本机语音朗读失败", null)
            if (current != null) emit(current.id, "error", "本机语音朗读失败")
        }
    }

    private fun failPending(code: String, message: String) {
        clearSinkWait()
        val pending = pendingSpeech ?: return
        pendingSpeech = null
        pending.result.error(code, message, null)
    }

    private fun started(token: String?) {
        val current = utterance ?: return
        if (destroyed || token != current.token || current.started) return
        current.started = true
        emit(current.id, "started")
    }

    private fun finished(token: String?, type: String) {
        val current = utterance ?: return
        if (destroyed || token != current.token) return
        utterance = null
        emit(current.id, type, if (type == "error") "本机语音朗读失败" else null)
    }

    fun stop() {
        clearSinkWait()
        val pending = pendingSpeech
        pendingSpeech = null
        if (pending != null) {
            pending.result.error("tts_stopped", "朗读已停止", null)
            emit(pending.speech.id, "stopped")
        }
        val current = utterance
        utterance = null // Invalidate before calling engine.stop, which may call back synchronously.
        if (current != null) emit(current.id, "stopped")
        try { tts?.stop() } catch (_: RuntimeException) { }
    }

    private fun clearSinkWait() {
        main.removeCallbacks(sinkTimeout)
        waitingForSink = false
    }

    private fun emit(id: String, type: String, message: String? = null) {
        check(Looper.myLooper() == Looper.getMainLooper())
        if (destroyed) return
        sink?.success(mutableMapOf<String, Any>("id" to id, "type" to type).apply {
            if (message != null) put("message", message)
        })
    }

    fun destroy() {
        if (destroyed) return
        val pending = recognition
        recognition = null
        pending?.result?.error("voice_destroyed", "语音页面已关闭", null)
        if (pending != null) {
            @Suppress("DEPRECATION")
            try { activity.finishActivity(pending.requestCode) } catch (_: RuntimeException) { }
        }
        failPending("voice_destroyed", "语音页面已关闭")
        stop()
        releaseCallOutput()
        destroyed = true
        main.removeCallbacksAndMessages(null)
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        sink = null
        releaseTts()
    }

    private fun releaseTts() {
        val engine = tts
        tts = null
        try { engine?.setOnUtteranceProgressListener(null) } catch (_: RuntimeException) { }
        try { engine?.stop() } catch (_: RuntimeException) { }
        try { engine?.shutdown() } catch (_: RuntimeException) { }
    }

    companion object {
        private const val FIRST_RECOGNITION_CODE = 20_000
        private const val LAST_RECOGNITION_CODE = 65_000
        private var recognitionCode = FIRST_RECOGNITION_CODE
        @Synchronized private fun nextRecognitionCode(): Int? =
            if (recognitionCode <= LAST_RECOGNITION_CODE) recognitionCode++ else null
    }
}
