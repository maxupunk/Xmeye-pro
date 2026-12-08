package com.master.xmeyelocal.xmeye_local_pro

import android.Manifest
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.max

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL_NAME = "xmeye_local_pro/audio"
        private const val REQ_RECORD_AUDIO = 4401
    }

    private var methodChannel: MethodChannel? = null
    private var updaterChannel: UpdaterChannel? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val playExecutor: ExecutorService = Executors.newSingleThreadExecutor()

    private var audioTrack: AudioTrack? = null
    private var currentPlaySampleRate: Int = 8000

    @Volatile
    private var isRecordingMic: Boolean = false
    private var audioRecord: AudioRecord? = null
    private var echoCanceler: AcousticEchoCanceler? = null
    private var noiseSuppressor: NoiseSuppressor? = null
    private var recordThread: Thread? = null

    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingMicSampleRate: Int = 8000
    private var pendingMicChunkBytes: Int = 640

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
        methodChannel = channel
        channel.setMethodCallHandler { call, result ->
            handleMethodCall(call, result)
        }
        updaterChannel = UpdaterChannel(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    private fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "playPcm16" -> {
                val data = call.argument<ByteArray>("data")
                val sampleRate = call.argument<Int>("sampleRate") ?: 8000
                if (data != null && data.isNotEmpty()) {
                    playExecutor.execute {
                        writePcmToAudioTrack(data, sampleRate)
                    }
                }
                result.success(true)
            }
            "stopPlayback" -> {
                playExecutor.execute {
                    releaseAudioTrack()
                }
                result.success(true)
            }
            "startMicCapture" -> {
                val sampleRate = call.argument<Int>("sampleRate") ?: 8000
                val chunkBytes = call.argument<Int>("chunkBytes") ?: 640
                if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO)
                    != PackageManager.PERMISSION_GRANTED
                ) {
                    pendingPermissionResult = result
                    pendingMicSampleRate = sampleRate
                    pendingMicChunkBytes = chunkBytes
                    ActivityCompat.requestPermissions(
                        this,
                        arrayOf(Manifest.permission.RECORD_AUDIO),
                        REQ_RECORD_AUDIO
                    )
                } else {
                    val ok = startAudioRecordInternal(sampleRate, chunkBytes)
                    result.success(ok)
                }
            }
            "stopMicCapture" -> {
                stopAudioRecordInternal()
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_RECORD_AUDIO) {
            val pending = pendingPermissionResult
            pendingPermissionResult = null
            if (pending != null) {
                val granted = grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED
                if (granted) {
                    val ok = startAudioRecordInternal(pendingMicSampleRate, pendingMicChunkBytes)
                    pending.success(ok)
                } else {
                    pending.success(false)
                }
            }
        }
    }

    private fun ensureAudioTrack(sampleRate: Int): AudioTrack? {
        val validRate = sampleRate.coerceIn(4000, 48000)
        val existing = audioTrack
        if (existing != null &&
            existing.state == AudioTrack.STATE_INITIALIZED &&
            currentPlaySampleRate == validRate
        ) {
            if (existing.playState != AudioTrack.PLAYSTATE_PLAYING) {
                try {
                    existing.play()
                } catch (_: Exception) {
                }
            }
            return existing
        }

        releaseAudioTrack()
        return try {
            val minBuf = AudioTrack.getMinBufferSize(
                validRate,
                AudioFormat.CHANNEL_OUT_MONO,
                AudioFormat.ENCODING_PCM_16BIT
            )
            val bufferSize = max(minBuf, validRate / 2)
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build()
            val format = AudioFormat.Builder()
                .setSampleRate(validRate)
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                .build()
            val track = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                AudioTrack.Builder()
                    .setAudioAttributes(attrs)
                    .setAudioFormat(format)
                    .setBufferSizeInBytes(bufferSize)
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
                    .build()
            } else {
                AudioTrack(
                    attrs,
                    format,
                    bufferSize,
                    AudioTrack.MODE_STREAM,
                    0
                )
            }
            currentPlaySampleRate = validRate
            audioTrack = track
            track.play()
            track
        } catch (_: Exception) {
            null
        }
    }

    private fun writePcmToAudioTrack(data: ByteArray, sampleRate: Int) {
        try {
            val track = ensureAudioTrack(sampleRate) ?: return
            track.write(data, 0, data.size)
        } catch (_: Exception) {
        }
    }

    private fun releaseAudioTrack() {
        try {
            audioTrack?.pause()
            audioTrack?.flush()
            audioTrack?.release()
        } catch (_: Exception) {
        } finally {
            audioTrack = null
        }
    }

    private fun startAudioRecordInternal(sampleRate: Int, chunkBytes: Int): Boolean {
        stopAudioRecordInternal()
        val validRate = sampleRate.coerceIn(4000, 48000)
        val validChunk = chunkBytes.coerceIn(160, 4096)

        return try {
            val minBuf = AudioRecord.getMinBufferSize(
                validRate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT
            )
            if (minBuf <= 0) {
                return false
            }
            val bufferSize = max(minBuf * 2, validChunk * 4)

            var recorder = AudioRecord(
                MediaRecorder.AudioSource.VOICE_COMMUNICATION,
                validRate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                bufferSize
            )
            if (recorder.state != AudioRecord.STATE_INITIALIZED) {
                recorder.release()
                recorder = AudioRecord(
                    MediaRecorder.AudioSource.MIC,
                    validRate,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    bufferSize
                )
            }
            if (recorder.state != AudioRecord.STATE_INITIALIZED) {
                recorder.release()
                return false
            }

            try {
                if (AcousticEchoCanceler.isAvailable()) {
                    echoCanceler = AcousticEchoCanceler.create(recorder.audioSessionId)?.apply {
                        enabled = true
                    }
                }
                if (NoiseSuppressor.isAvailable()) {
                    noiseSuppressor = NoiseSuppressor.create(recorder.audioSessionId)?.apply {
                        enabled = true
                    }
                }
            } catch (_: Exception) {
            }

            audioRecord = recorder
            isRecordingMic = true
            recorder.startRecording()

            val worker = Thread({
                val buf = ByteArray(validChunk)
                while (isRecordingMic) {
                    val read = try {
                        recorder.read(buf, 0, validChunk)
                    } catch (_: Exception) {
                        -1
                    }
                    if (read > 0 && isRecordingMic) {
                        val copy = buf.copyOfRange(0, read)
                        mainHandler.post {
                            if (isRecordingMic) {
                                methodChannel?.invokeMethod("onMicPcmChunk", copy)
                            }
                        }
                    } else {
                        try {
                            Thread.sleep(5)
                        } catch (_: InterruptedException) {
                            break
                        }
                    }
                }
            }, "XmeyeMicCaptureThread")
            recordThread = worker
            worker.start()
            true
        } catch (_: Exception) {
            stopAudioRecordInternal()
            false
        }
    }

    private fun stopAudioRecordInternal() {
        isRecordingMic = false
        try {
            recordThread?.join(250)
        } catch (_: Exception) {
        }
        recordThread = null

        try {
            echoCanceler?.release()
        } catch (_: Exception) {
        }
        echoCanceler = null

        try {
            noiseSuppressor?.release()
        } catch (_: Exception) {
        }
        noiseSuppressor = null

        try {
            val rec = audioRecord
            if (rec != null) {
                if (rec.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                    rec.stop()
                }
                rec.release()
            }
        } catch (_: Exception) {
        } finally {
            audioRecord = null
        }
    }

    override fun onDestroy() {
        updaterChannel?.dispose()
        updaterChannel = null
        stopAudioRecordInternal()
        playExecutor.execute {
            releaseAudioTrack()
        }
        super.onDestroy()
    }
}
