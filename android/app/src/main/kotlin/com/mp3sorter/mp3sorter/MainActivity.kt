package com.mp3sorter.mp3sorter

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.nio.ByteOrder
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val worker = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mp3sorter/decode")
            .setMethodCallHandler { call, result ->
                if (call.method != "pcm") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val path = call.argument<String>("path")!!
                val seconds = call.argument<Int>("seconds") ?: 120
                worker.execute {
                    try {
                        val (rate, bytes) = decodeMono(path, seconds)
                        runOnUiThread { result.success(mapOf("rate" to rate, "pcm" to bytes)) }
                    } catch (e: Throwable) {
                        runOnUiThread { result.error("decode", e.message ?: e.javaClass.simpleName, null) }
                    }
                }
            }
    }

    /**
     * The first [seconds] of [path] as 16-bit little-endian mono PCM at the
     * file's own rate (channels averaged), for fingerprinting. Decoded with
     * the phone's own codecs; nothing leaves the device here.
     */
    private fun decodeMono(path: String, seconds: Int): Pair<Int, ByteArray> {
        val ex = MediaExtractor()
        ex.setDataSource(path)
        var track = -1
        for (i in 0 until ex.trackCount) {
            if (ex.getTrackFormat(i).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true) {
                track = i
                break
            }
        }
        require(track >= 0) { "no audio track" }
        ex.selectTrack(track)
        val format = ex.getTrackFormat(track)
        val codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
        codec.configure(format, null, null, 0)
        codec.start()
        var rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        val out = ByteArrayOutputStream()
        var wanted = rate.toLong() * seconds
        var written = 0L
        val info = MediaCodec.BufferInfo()
        var inputDone = false
        try {
            while (written < wanted) {
                if (!inputDone) {
                    val i = codec.dequeueInputBuffer(10_000)
                    if (i >= 0) {
                        val buf = codec.getInputBuffer(i)!!
                        val n = ex.readSampleData(buf, 0)
                        if (n < 0) {
                            codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            codec.queueInputBuffer(i, 0, n, ex.sampleTime, 0)
                            ex.advance()
                        }
                    }
                }
                val o = codec.dequeueOutputBuffer(info, 10_000)
                if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val f = codec.outputFormat
                    rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                    wanted = rate.toLong() * seconds
                } else if (o >= 0) {
                    val buf = codec.getOutputBuffer(o)!!.order(ByteOrder.LITTLE_ENDIAN)
                    buf.position(info.offset)
                    val shorts = buf.asShortBuffer()
                    val frames = (info.size / 2) / channels
                    for (f in 0 until frames) {
                        if (written >= wanted) break
                        var sum = 0
                        for (c in 0 until channels) sum += shorts.get(f * channels + c)
                        val s = sum / channels
                        out.write(s and 0xFF)
                        out.write((s shr 8) and 0xFF)
                        written++
                    }
                    codec.releaseOutputBuffer(o, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                }
            }
        } finally {
            codec.stop()
            codec.release()
            ex.release()
        }
        return Pair(rate, out.toByteArray())
    }
}
