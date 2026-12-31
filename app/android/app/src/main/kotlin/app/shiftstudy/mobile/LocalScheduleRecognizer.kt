package app.shiftstudy.mobile

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Rect
import com.googlecode.tesseract.android.TessBaseAPI
import com.googlecode.tesseract.android.TessBaseAPI.PageIteratorLevel.RIL_TEXTLINE
import com.googlecode.tesseract.android.TessBaseAPI.PageIteratorLevel.RIL_WORD
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

internal data class LocalWord(val text: String, val boundingBox: Rect, val confidence: Float)
internal data class LocalText(val text: String, val words: List<LocalWord>)

/** One recognizer per document. Only the bundled language model is written to storage. */
internal class LocalScheduleRecognizer(
    context: Context,
    private val maxChars: Int,
    private val lifetime: OcrServiceLifetime,
) : AutoCloseable {
    private val api = TessBaseAPI()
    private val timer = Executors.newSingleThreadScheduledExecutor()

    init {
        try {
            if (!api.init(modelRoot(context).absolutePath, "eng", TessBaseAPI.OEM_LSTM_ONLY)) {
                throw IOException("Could not initialize the on-device reader.")
            }
        } catch (error: Throwable) {
            close()
            throw error
        }
    }

    fun recognize(bitmap: Bitmap, roster: Boolean, cell: Boolean = false): LocalText {
        lifetime.ensureActive()
        api.setPageSegMode(
            when {
                cell -> TessBaseAPI.PageSegMode.PSM_SINGLE_LINE
                roster -> TessBaseAPI.PageSegMode.PSM_SINGLE_BLOCK
                else -> TessBaseAPI.PageSegMode.PSM_AUTO
            },
        )
        api.setImage(bitmap)
        try {
            // Only the HOCR entry point exposes Tesseract's cancellation monitor.
            // Consume the native word iterator from that pass without running OCR again.
            val lock = Any()
            var finished = false
            var expired = false
            val timeout = timer.schedule(Runnable {
                synchronized(lock) {
                    if (!finished) {
                        expired = true
                        api.stop()
                    }
                }
            }, 60, TimeUnit.SECONDS)
            try {
                api.getHOCRText(0)
            } finally {
                synchronized(lock) { finished = true }
                timeout.cancel(false)
            }
            lifetime.ensureActive()
            if (expired) throw TimeoutException()
            val iterator = api.getResultIterator() ?: return LocalText("", emptyList())
            try {
                val words = mutableListOf<LocalWord>()
                val text = StringBuilder()
                iterator.begin()
                do {
                    val word = iterator.getUTF8Text(RIL_WORD)?.trim().orEmpty()
                    if (word.isEmpty()) continue
                    if (text.isNotEmpty()) {
                        text.append(if (iterator.isAtBeginningOf(RIL_TEXTLINE)) '\n' else ' ')
                    }
                    if (word.length > maxChars - text.length) {
                        throw IOException("Too much text. Choose a smaller image or PDF.")
                    }
                    text.append(word)
                    val box = iterator.getBoundingRect(RIL_WORD) ?: continue
                    if (!box.isEmpty) words.add(LocalWord(word, box, iterator.confidence(RIL_WORD) / 100f))
                } while (iterator.next(RIL_WORD))
                return LocalText(text.toString(), words)
            } finally {
                iterator.delete()
            }
        } finally {
            api.clear()
        }
    }

    override fun close() {
        timer.shutdownNow()
        api.recycle()
    }

    private companion object {
        const val MODEL = "tessdata/eng.traineddata"
        const val SHA256 = "7d4322bd2a7749724879683fc3912cb542f19906c83bcc1a52132556427170b2"

        fun modelRoot(context: Context): File {
            val root = File(context.noBackupFilesDir, "ocr-$SHA256")
            val model = File(root, MODEL)
            if (model.isFile && model.valid()) return root
            val dir = requireNotNull(model.parentFile)
            if (!dir.mkdirs() && !dir.isDirectory) throw IOException("Reader storage unavailable.")
            val temp = File.createTempFile("english", ".tmp", dir)
            try {
                context.assets.open(MODEL).use { input ->
                    temp.outputStream().use { output -> input.copyTo(output) }
                }
                if (!temp.valid() || !temp.renameTo(model)) throw IOException("Invalid reader data.")
            } finally {
                temp.delete()
            }
            return root
        }

        fun File.valid(): Boolean {
            val digest = MessageDigest.getInstance("SHA-256")
            inputStream().use { input ->
                val buffer = ByteArray(65536)
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    digest.update(buffer, 0, count)
                }
            }
            return digest.digest().joinToString("") { "%02x".format(it) } == SHA256
        }
    }
}
