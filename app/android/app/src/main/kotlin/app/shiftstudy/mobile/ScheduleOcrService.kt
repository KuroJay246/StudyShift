package app.shiftstudy.mobile

import android.app.Service
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Message
import android.os.Messenger
import android.util.Log
import com.google.mlkit.common.MlKit
import java.io.IOException
import java.util.concurrent.TimeoutException

internal class ScheduleOcrService : Service() {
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
        worker.quitSafely()
        super.onDestroy()
    }

    private fun extract(request: Message) {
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
                contentResolver,
                uri,
                name,
                rosterTable = data.getBoolean(KEY_ROSTER_TABLE),
                forceVisualVerification = data.getBoolean(KEY_FORCE_VISUAL_VERIFICATION),
                initializeRecognizer = {
                    // The isolated process has no ML Kit initializer provider.
                    // Selectable PDFs do not need the recognizer at all.
                    ScheduleOcrMlKitInitializer.initialize(applicationContext)
                },
            )
            result.data.putString(KEY_TEXT, document.text)
            result.data.putString(KEY_EXTRACTION_ID, document.extractionRunId)
            result.data.putString(KEY_TOKENS, document.tokens.toJsonWithinLimit())
            result.data.putBoolean(
                KEY_VISUAL_VERIFICATION_INCOMPLETE,
                document.visualVerificationIncomplete,
            )
        } catch (error: Exception) {
            Log.w(TAG, "Schedule OCR failed (${error.javaClass.simpleName}).")
            result.data.putString(
                KEY_ERROR_CODE,
                if (error is TimeoutException) ERROR_VISUAL_VERIFICATION_TIMEOUT else ERROR_OCR_FAILED,
            )
            result.data.putString(
                KEY_ERROR,
                if (error is TimeoutException) {
                    "Visual verification timed out."
                } else {
                    "Text could not be read from this file. Try a clearer image or a smaller PDF."
                },
            )
        }
        runCatching { replyTo.send(result) }
    }

    companion object {
        private const val TAG = "StudyShiftOCR"
        const val MESSAGE_EXTRACT = 1
        const val MESSAGE_RESULT = 2
        const val KEY_URI = "uri"
        const val KEY_NAME = "name"
        const val KEY_ROSTER_TABLE = "rosterTable"
        const val KEY_FORCE_VISUAL_VERIFICATION = "forceVisualVerification"
        const val KEY_TEXT = "text"
        const val KEY_EXTRACTION_ID = "extractionId"
        const val KEY_TOKENS = "tokens"
        const val KEY_VISUAL_VERIFICATION_INCOMPLETE = "visualVerificationIncomplete"
        const val KEY_ERROR_CODE = "errorCode"
        const val KEY_ERROR = "error"
        const val ERROR_VISUAL_VERIFICATION_TIMEOUT = "visual_verification_timeout"
        const val ERROR_OCR_FAILED = "ocr_failed"
    }
}

private object ScheduleOcrMlKitInitializer {
    private val gate = ProcessInitializationGate()

    fun initialize(context: Context) {
        gate.initialize { MlKit.initialize(context) }
    }
}

private const val MAX_OCR_LAYOUT_JSON_CHARS = 300_000

internal fun List<OcrTextToken>.toJsonWithinLimit(): String = buildString {
    append('[')
    var count = 0
    for (token in this@toJsonWithinLimit) {
        val value = buildString {
            append("{\"text\":")
            append(token.text.toJsonString())
            append(",\"left\":").append(token.left.toDouble())
            append(",\"top\":").append(token.top.toDouble())
            append(",\"right\":").append(token.right.toDouble())
            append(",\"bottom\":").append(token.bottom.toDouble())
            append(",\"page\":").append(token.page)
            append(",\"observationId\":")
            append(token.observationId?.toJsonString() ?: "null")
            append(",\"recognitionPassId\":")
            append(token.recognitionPassId?.toJsonString() ?: "null")
            append(",\"source\":").append(token.source.toJsonString())
            append(",\"geometryOrigin\":").append(token.geometryOrigin.toJsonString())
            append(",\"confidence\":")
            token.confidence?.let { append(it.toDouble()) } ?: append("null")
            append(",\"visualRegions\":[")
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
            append('}')
        }
        val extra = value.length + if (count == 0) 0 else 1
        if (length + extra + 1 > MAX_OCR_LAYOUT_JSON_CHARS) {
            throw IOException(
                "This document has too much positioned text to verify completely. " +
                    "Choose fewer pages or a smaller export.",
            )
        }
        if (count++ > 0) append(',')
        append(value)
    }
    append(']')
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
