package cloud.printbot.app

import android.app.Activity
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.print.PageRange
import android.print.PrintAttributes
import android.print.PrintDocumentAdapter
import android.print.PrintDocumentInfo
import android.print.PrintJob
import android.print.PrintManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.FileOutputStream
import java.io.IOException
import kotlin.concurrent.thread

/**
 * Android's own print screen for a PDF made in the app: pickup labels (lib/core/print/printer.dart). Answers true once
 * the job is on its way to the printer and false when the person closed the screen; it doesn't wait for the paper.
 */
class PdfPrinter(private val activity: Activity) : MethodChannel.MethodCallHandler {
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "print") return result.notImplemented()
        val pdf = call.argument<ByteArray>("pdf")
        val name = call.argument<String>("name") ?: "PrintBot"
        val width = call.argument<Int>("width") ?: 0
        val height = call.argument<Int>("height") ?: 0
        val manager = activity.getSystemService(PrintManager::class.java)
        if (pdf == null || width <= 0 || height <= 0) return result.error("BAD_DOCUMENT", "Nothing to print", null)
        if (manager == null) return result.error("NO_PRINTING", "This phone can't print", null)

        var job: PrintJob? = null
        val document = Document(pdf, name, call.argument<Int>("pages") ?: 1) { answer(job, result) }
        val attributes = PrintAttributes.Builder()
            .setMediaSize(PrintAttributes.MediaSize("printbot_${width}x$height", "Label", width, height))
            .setMinMargins(PrintAttributes.Margins.NO_MARGINS)
            .setColorMode(PrintAttributes.COLOR_MODE_MONOCHROME)
            .build()
        try {
            job = manager.print(name, document, attributes)
        } catch (error: RuntimeException) {
            // No print service at all (some tablets and work profiles).
            result.error("NO_PRINTING", error.message, null)
        }
    }

    /** The screen has closed. Android settles what became of the job a moment later. */
    private fun answer(job: PrintJob?, result: MethodChannel.Result, tries: Int = 0) {
        when {
            job == null || job.isCancelled -> result.success(false)
            job.isFailed -> result.error("PRINT_FAILED", "The printer didn't take it", null)
            job.isQueued || job.isStarted || job.isBlocked || job.isCompleted -> result.success(true)
            tries >= 20 -> result.success(false)
            else -> Handler(Looper.getMainLooper()).postDelayed({ answer(job, result, tries + 1) }, 150)
        }
    }

    private class Document(
        private val pdf: ByteArray,
        private val name: String,
        private val pages: Int,
        private val closed: () -> Unit,
    ) : PrintDocumentAdapter() {
        override fun onLayout(old: PrintAttributes?, new: PrintAttributes?, signal: CancellationSignal?, callback: LayoutResultCallback, extras: Bundle?) {
            if (signal?.isCanceled == true) return callback.onLayoutCancelled()
            // The same pages whatever paper is chosen: Android fits them on it.
            val info = PrintDocumentInfo.Builder("$name.pdf").setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT).setPageCount(pages).build()
            callback.onLayoutFinished(info, old != new)
        }

        override fun onWrite(ranges: Array<out PageRange>?, destination: ParcelFileDescriptor, signal: CancellationSignal?, callback: WriteResultCallback) {
            thread(name = "print-label") {
                val written = try {
                    FileOutputStream(destination.fileDescriptor).use { it.write(pdf) }
                    true
                } catch (error: IOException) {
                    false
                }
                Handler(Looper.getMainLooper()).post {
                    when {
                        signal?.isCanceled == true -> callback.onWriteCancelled()
                        written -> callback.onWriteFinished(arrayOf(PageRange.ALL_PAGES))
                        else -> callback.onWriteFailed(null)
                    }
                }
            }
        }

        override fun onFinish() = closed()
    }
}
