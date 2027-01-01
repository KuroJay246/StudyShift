package app.shiftstudy.mobile

import android.app.Service
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Message
import android.os.Messenger
import android.os.ParcelFileDescriptor
import android.util.Log
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.InterruptedIOException
import java.io.OutputStream
import java.util.concurrent.TimeoutException

internal class OcrServiceLifetime {
    @Volatile var retired = false
        private set

    fun retire() {
        retired = true
    }

    fun ensureActive() {
        if (retired) throw InterruptedIOException("Document reader closed.")
    }
}

internal class ScheduleOcrService : Service() {
    private val lifetime = OcrServiceLifetime()
    private lateinit var worker: HandlerThread
    private lateinit var messenger: Messenger

    override fun onCreate() {
        super.onCreate()
        worker = HandlerThread("studyshift-schedule-ocr").apply { start() }
        messenger = Messenger(
            Handler(worker.looper) { request ->
                extract(request)
                true
            },
        )
    }

    override fun onBind(intent: Intent?): IBinder = messenger.binder

    override fun onDestroy() {
        // The last client can unbind while a native pass is still running.
        // quitSafely alone drains queued messages and cannot stop that pass.
        lifetime.retire()
        worker.quitSafely()
        super.onDestroy()
    }

    private fun extract(request: Message) {
        if (lifetime.retired) return
        val replyTo = request.replyTo ?: return
        val data = request.data
        val name = data.getString(KEY_NAME)
        val uri = data.getString(KEY_URI)?.let(Uri::parse)
        val result = Message.obtain(null, MESSAGE_RESULT)
        result.data = Bundle()
        try {
            if (name.isNullOrBlank() || uri?.scheme != "content") {
                throw IOException("The selected document could not be opened.")
            }
            val document = ScheduleOcrReader.extract(
                applicationContext,
                uri,
                name,
                rosterTable = data.getBoolean(KEY_ROSTER_TABLE),
                forceVisualVerification = data.getBoolean(KEY_FORCE_VISUAL_VERIFICATION),
                lifetime = lifetime,
            )
            lifetime.ensureActive()
            val layout = document.tokens.toPipeLayout()
            lifetime.ensureActive()
            result.data.putString(KEY_EXTRACTION_ID, document.extractionRunId)
            result.data.putBoolean(
                KEY_VISUAL_VERIFICATION_INCOMPLETE,
                document.visualVerificationIncomplete,
            )
            // Messenger has a shared, limited Binder buffer. Pass only the read
            // descriptor and metadata. The private worker writes off the UI thread.
            val (reader, writer) = ParcelFileDescriptor.createPipe()
            ParcelFileDescriptor.AutoCloseOutputStream(writer).use { output ->
                reader.use {
                    result.data.putParcelable(KEY_PAYLOAD, it)
                    replyTo.send(result)
                }
                writeOcrPayload(output, document.text, layout)
            }
        } catch (error: Exception) {
            if (lifetime.retired) return
            Log.w(TAG, "Schedule OCR failed (${error.javaClass.simpleName}).")
            // Never resend a closed descriptor. An interrupted stream also
            // reports failure to the reader, whose completion guard runs once.
            result.data = Bundle()
            result.data.putString(
                KEY_ERROR_CODE,
                when (error) {
                    is TimeoutException -> ERROR_VISUAL_VERIFICATION_TIMEOUT
                    is OversizedVisualLayout -> "ocr_layout_limit"
                    else -> ERROR_OCR_FAILED
                },
            )
            result.data.putString(
                KEY_ERROR,
                if (error is TimeoutException) {
                    "Visual verification timed out."
                } else {
                    "Text could not be read from this file. Try a clearer image or a smaller PDF."
                },
            )
            runCatching { replyTo.send(result) }
                .onFailure { Log.w(TAG, "Unable to deliver document reader error.") }
        }
    }

    companion object {
        private const val TAG = "StudyShiftOCR"
        const val MESSAGE_EXTRACT = 1
        const val MESSAGE_RESULT = 2
        const val KEY_URI = "uri"
        const val KEY_NAME = "name"
        const val KEY_ROSTER_TABLE = "rosterTable"
        const val KEY_FORCE_VISUAL_VERIFICATION = "forceVisualVerification"
        const val KEY_PAYLOAD = "payload"
        const val KEY_EXTRACTION_ID = "extractionId"
        const val KEY_VISUAL_VERIFICATION_INCOMPLETE = "visualVerificationIncomplete"
        const val KEY_ERROR_CODE = "errorCode"
        const val KEY_ERROR = "error"
        const val ERROR_VISUAL_VERIFICATION_TIMEOUT = "visual_verification_timeout"
        const val ERROR_OCR_FAILED = "ocr_failed"
    }
}

internal class OversizedVisualLayout : IOException(
    "This document has too much positioned text to verify completely. Choose fewer pages or a smaller export.",
)

private const val MAX_OCR_LAYOUT_JSON_CHARS = 300_000

// Allow several blocks of observations on the pipe, retaining the existing
// single-observation, character, page, pixel and token count guards.
internal const val MAX_PIPE_LAYOUT_CHARS = 4 * MAX_OCR_LAYOUT_JSON_CHARS
private const val MAX_PIPE_TEXT_CHARS = 500_000

internal fun writeOcrPayload(stream: OutputStream, text: String, layout: String) {
    val output = DataOutputStream(stream)
    fun field(value: String, limit: Int) {
        if (value.length > limit) throw IOException("Oversized document field")
        val bytes = value.encodeToByteArray(throwOnInvalidSequence = true)
        output.writeInt(bytes.size)
        output.write(bytes)
    }
    field(text, MAX_PIPE_TEXT_CHARS)
    field(layout, MAX_PIPE_LAYOUT_CHARS)
    output.flush()
}

internal fun readOcrPayload(stream: InputStream): Pair<String, String> {
    val input = DataInputStream(stream)
    fun field(limit: Int): String {
        val length = input.readInt()
        // UTF-8 needs at most three bytes per UTF-16 code unit.
        if (length !in 0..(3 * limit)) throw IOException("Invalid document field size")
        val bytes = ByteArray(length)
        input.readFully(bytes)
        val value = bytes.decodeToString(throwOnInvalidSequence = true)
        if (value.length > limit) throw IOException("Oversized document field")
        return value
    }
    val text = field(MAX_PIPE_TEXT_CHARS)
    val layout = field(MAX_PIPE_LAYOUT_CHARS)
    if (input.read() != -1) throw IOException("Unexpected document data")
    return text to layout
}

// Dense sheets can exceed the pipe budget just from repeating field names.
// Keep every observation and the same byte/character limits. Only the token
// envelope changes. Region objects still use the standard evidence schema.
internal fun List<OcrTextToken>.toPipeLayout(): String = try {
    toJsonWithinLimit(MAX_PIPE_LAYOUT_CHARS)
} catch (_: OversizedVisualLayout) {
    toJsonWithinLimit(MAX_PIPE_LAYOUT_CHARS, compact = true)
}

internal fun List<OcrTextToken>.toJsonWithinLimit(
    maxChars: Int = MAX_OCR_LAYOUT_JSON_CHARS,
    compact: Boolean = false,
): String = buildString {
    if (compact) append("{\"layoutV1\":")
    append('[')
    var count = 0
    for (token in this@toJsonWithinLimit) {
        val value = buildString {
            fun field(key: String) {
                append(',')
                if (!compact) append('"').append(key).append("\":")
            }
            if (compact) append('[') else append("{\"text\":")
            append(token.text.toJsonString())
            field("left")
            append(token.left.toDouble())
            field("top")
            append(token.top.toDouble())
            field("right")
            append(token.right.toDouble())
            field("bottom")
            append(token.bottom.toDouble())
            field("page")
            append(token.page)
            field("observationId")
            append(token.observationId?.toJsonString() ?: "null")
            field("recognitionPassId")
            append(token.recognitionPassId?.toJsonString() ?: "null")
            field("source")
            append(token.source.toJsonString())
            field("geometryOrigin")
            append(token.geometryOrigin.toJsonString())
            field("confidence")
            token.confidence?.let { append(it.toDouble()) } ?: append("null")
            field("visualRegions")
            append('[')
            token.visualRegions.forEachIndexed { index, region ->
                if (index > 0) append(',')
                append("{\"id\":").append(region.id.toJsonString())
                append(",\"page\":").append(region.page)
                append(",\"left\":").append(region.left.toDouble())
                append(",\"top\":").append(region.top.toDouble())
                append(",\"right\":").append(region.right.toDouble())
                append(",\"bottom\":").append(region.bottom.toDouble())
                append(",\"argb\":").append(region.argb.toLong() and 0xFFFFFFFFL)
                append(",\"confidence\":").append(region.confidence.toDouble())
                append(",\"source\":").append(region.source.toJsonString())
                append('}')
            }
            append(']')
            append(if (compact) ']' else '}')
        }
        val extra = value.length + if (count == 0) 0 else 1
        if (value.length > MAX_OCR_LAYOUT_JSON_CHARS || length + extra + (if (compact) 2 else 1) > maxChars) {
            throw OversizedVisualLayout()
        }
        if (count++ > 0) append(',')
        append(value)
    }
    append(']')
    if (compact) append('}')
}

private fun String.toJsonString(): String = buildString(length + 2) {
    append('"')
    for (character in this@toJsonString) {
        when (character) {
            '"' -> append("\\\"")
            '\\' -> append("\\\\")
            '\b' -> append("\\b")
            '\u000C' -> append("\\f")
            '\n' -> append("\\n")
            '\r' -> append("\\r")
            '\t' -> append("\\t")
            else -> if (character < ' ') {
                append("\\u")
                append(character.code.toString(16).padStart(4, '0'))
            } else {
                append(character)
            }
        }
    }
    append('"')
}
