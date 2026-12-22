package cloud.printbot.app

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterFragmentActivity
import java.io.File

// A FragmentActivity: local_auth's biometric prompt needs one.
class MainActivity : FlutterFragmentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        prepareShare(intent)
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            // Android 12+ would fade its launch screen out over Flutter's first frame. That frame is the same picture
            // (the robot on brand blue, lib/screens/shell.dart SplashScreen), so remove it at once: a fade overlaps the
            // opening animation and ghosts two robots.
            splashScreen.setOnExitAnimationListener { view -> view.remove() }
        }
    }

    override fun onNewIntent(intent: Intent) {
        prepareShare(intent)
        super.onNewIntent(intent)
    }

    /**
     * Files shared to PrintBot (SEND / SEND_MULTIPLE), before Flutter and receive_sharing_intent see them:
     * - the shared file's address is not a link to a screen: Flutter would open it as a route (React Native only reads
     *   the address of VIEW intents), so it is dropped; the files stay in EXTRA_STREAM;
     * - a file from the Files app (a document URI) is copied into the app's cache first: the plugin turns those into
     *   paths in shared storage (/storage/emulated/0/...) that the app isn't allowed to read, so the upload failed.
     */
    private fun prepareShare(intent: Intent?) {
        if (intent == null || (intent.action != Intent.ACTION_SEND && intent.action != Intent.ACTION_SEND_MULTIPLE)) return
        if (intent.data != null) intent.setDataAndType(null, intent.type)
        clearOldCopies()
        try {
            if (intent.action == Intent.ACTION_SEND) {
                val uri = streamOf(intent) ?: return
                intent.putExtra(Intent.EXTRA_STREAM, readable(uri))
            } else {
                val uris = streamsOf(intent) ?: return
                intent.putParcelableArrayListExtra(Intent.EXTRA_STREAM, ArrayList(uris.map { readable(it) }))
            }
        } catch (_: Exception) {
            // Leave the share as it came: the app says it couldn't open it.
        }
    }

    @Suppress("DEPRECATION")
    private fun streamOf(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java) else intent.getParcelableExtra(Intent.EXTRA_STREAM)

    @Suppress("DEPRECATION")
    private fun streamsOf(intent: Intent): List<Uri>? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java) else intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)

    /** A document URI copied to cache/shared/<time>/<its name>; any other URI as it is. */
    private fun readable(uri: Uri): Uri {
        if (uri.scheme != "content" || !DocumentsContract.isDocumentUri(this, uri)) return uri
        val name = displayName(uri)?.replace('/', '_')?.takeIf { it.isNotBlank() && it != "." && it != ".." } ?: "Shared file"
        val folder = File(cacheDir, "shared/${System.nanoTime()}").apply { mkdirs() }
        val target = File(folder, name)
        val input = contentResolver.openInputStream(uri) ?: return uri
        input.use { source -> target.outputStream().use { source.copyTo(it) } }
        return Uri.fromFile(target)
    }

    /** Copies from earlier shares, once they're a day old (the upload is long done by then). */
    private fun clearOldCopies() {
        val dayAgo = System.currentTimeMillis() - 24 * 60 * 60 * 1000L
        File(cacheDir, "shared").listFiles()?.filter { it.lastModified() < dayAgo }?.forEach { it.deleteRecursively() }
    }

    private fun displayName(uri: Uri): String? =
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) cursor.getString(0) else null
        }
}
