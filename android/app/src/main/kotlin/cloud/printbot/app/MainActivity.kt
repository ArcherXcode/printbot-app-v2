package cloud.printbot.app

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.media.AudioAttributes
import android.media.Ringtone
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Parcelable
import android.os.PersistableBundle
import android.provider.OpenableColumns
import android.util.Log
import android.view.WindowManager
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileNotFoundException
import java.io.InputStream
import java.io.OutputStream

// A FragmentActivity: plugins that show Android's own sheets expect one.
class MainActivity : FlutterFragmentActivity() {
    /** Shared files the app wasn't allowed to read, until Flutter takes the count (lib/core/share/shared_files.dart). */
    private var unreadableFiles = 0
    private var shareChannel: MethodChannel? = null
    private var deviceChannel: MethodChannel? = null
    private var updateChannel: MethodChannel? = null
    private var printChannel: MethodChannel? = null
    private var sound: Ringtone? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // An activity Android re-creates gets the same share again: it is made safe again, but not reported twice.
        onlyOwnLinks(intent)
        prepareShare(intent, report = savedInstanceState == null)
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            // Android 12+ would fade its launch screen out over Flutter's first frame. That frame is the same picture
            // (the robot on brand blue, lib/screens/shell.dart SplashScreen), so remove it at once: a fade overlaps the
            // opening animation and ghosts two robots.
            splashScreen.setOnExitAnimationListener { view -> view.remove() }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method == "takeUnreadable") {
                    result.success(unreadableFiles)
                    unreadableFiles = 0
                } else {
                    result.notImplemented()
                }
            }
        }
        // The phone's model, the default name of a passkey made on it (lib/features/device/device_model.dart).
        deviceChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DEVICE_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "model" -> result.success(deviceModel())
                    "private" -> {
                        if (call.arguments == true) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        result.success(null)
                    }
                    "notificationSound" -> {
                        playNotificationSound()
                        result.success(null)
                    }
                    "copySecret" -> result.success(copySecret(call.arguments as? String))
                    else -> result.notImplemented()
                }
            }
        }
        updateChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATE_CHANNEL).also { it.setMethodCallHandler(AppUpdates(this)) }
        // Pickup labels for shops (lib/core/print/printer.dart).
        printChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PRINT_CHANNEL).also { it.setMethodCallHandler(PdfPrinter(this)) }
    }

    /** The person's own notification sound, at the notification volume: silent when the phone is. */
    private fun playNotificationSound() {
        try {
            val uri = RingtoneManager.getActualDefaultRingtoneUri(this, RingtoneManager.TYPE_NOTIFICATION) ?: return
            sound?.stop()
            sound = RingtoneManager.getRingtone(applicationContext, uri)?.apply {
                audioAttributes = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                play()
            }
        } catch (error: RuntimeException) {
            // A sound file that is gone or can't be read.
            Log.w(TAG, "Couldn't play the notification sound", error)
        }
    }

    private fun copySecret(text: String?): Boolean {
        val clipboard = getSystemService(ClipboardManager::class.java)
        if (text == null || clipboard == null) return false
        val clip = ClipData.newPlainText("PrintBot", text)
        clip.description.extras = PersistableBundle().apply { putBoolean("android.content.extra.IS_SENSITIVE", true) }
        clipboard.setPrimaryClip(clip)
        return true
    }

    /** "Google Pixel 8", "Samsung SM-S918B": the maker, unless the model already starts with it, then the model. */
    private fun deviceModel(): String {
        val maker = Build.MANUFACTURER.orEmpty().trim().replaceFirstChar { it.titlecase() }
        val model = Build.MODEL.orEmpty().trim()
        return when {
            model.isEmpty() -> maker
            maker.isEmpty() || model.startsWith(maker, ignoreCase = true) -> model
            else -> "$maker $model"
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        shareChannel?.setMethodCallHandler(null)
        shareChannel = null
        deviceChannel?.setMethodCallHandler(null)
        deviceChannel = null
        updateChannel?.setMethodCallHandler(null)
        updateChannel = null
        printChannel?.setMethodCallHandler(null)
        printChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        onlyOwnLinks(intent)
        val sharedFiles = prepareShare(intent, report = true)
        try {
            super.onNewIntent(intent)
        } catch (error: RuntimeException) {
            // receive_sharing_intent reads the share on this thread and lets any error through, which would close the
            // app. prepareShare leaves it nothing that should fail; if it still does, the share is lost, not the app.
            if (sharedFiles == 0) throw error
            Log.w(TAG, "Couldn't take a share", error)
            reportUnreadable(sharedFiles)
        }
    }

    /**
     * Another app can start this one with a VIEW intent of its own making. Only PrintBot's links pass; the share plugin
     * would copy any other address into the cache under a name that app chose, which could reach PrintBot's own files.
     */
    private fun onlyOwnLinks(intent: Intent?) {
        if (intent == null || intent.action != Intent.ACTION_VIEW) return
        if (intent.type == null && intent.data?.scheme.equals("expoprintbotapp", ignoreCase = true)) return
        intent.setDataAndType(null, null)
        intent.action = Intent.ACTION_MAIN
    }

    /**
     * Files shared to PrintBot (SEND / SEND_MULTIPLE), before Flutter and receive_sharing_intent see them. Returns how
     * many files the share holds (0: not a share of files).
     * - the shared file's address is not a link to a screen: Flutter would open it as a route (React Native only reads
     *   the address of VIEW intents), so it is dropped; the files stay in EXTRA_STREAM;
     * - every shared file is copied into the app's cache, and the plugin gets the copy: it turns a document URI from the
     *   Files app into a path in shared storage that the app isn't allowed to read (the upload failed), and it reads any
     *   other content URI on the main thread with nothing to catch an error, so a file the app wasn't allowed to read
     *   (a SecurityException) closed the app;
     * - a file the app can't read is left out and counted for Flutter, which says so; when none is left, the plugin
     *   doesn't see the share at all.
     */
    private fun prepareShare(intent: Intent?, report: Boolean): Int {
        if (intent == null || (intent.action != Intent.ACTION_SEND && intent.action != Intent.ACTION_SEND_MULTIPLE)) return 0
        if (intent.data != null) intent.setDataAndType(null, intent.type)
        clearOldCopies()
        val shared = try {
            streamsOf(intent)
        } catch (error: RuntimeException) {
            // Extras that can't be read (a bad parcel, not a URI): nothing in it can be opened.
            Log.w(TAG, "Couldn't read a share", error)
            hideFromPlugin(intent)
            if (report) reportUnreadable(1)
            return 1
        }
        if (shared.isEmpty()) return 0 // Text or a link: no file to read.
        val copies = shared.mapNotNull { readable(it) }
        if (report && copies.size < shared.size) reportUnreadable(shared.size - copies.size)
        when {
            copies.isEmpty() -> hideFromPlugin(intent)
            intent.action == Intent.ACTION_SEND -> intent.putExtra(Intent.EXTRA_STREAM, copies.first())
            else -> intent.putParcelableArrayListExtra(Intent.EXTRA_STREAM, ArrayList(copies))
        }
        return shared.size
    }

    /** The plugin takes SEND intents that have a type; without one it leaves the share alone. */
    private fun hideFromPlugin(intent: Intent) {
        intent.removeExtra(Intent.EXTRA_STREAM)
        intent.removeExtra(Intent.EXTRA_TEXT)
        intent.setDataAndType(null, null)
    }

    private fun reportUnreadable(files: Int) {
        unreadableFiles += files
        // Flutter takes the count now if it's running; at a cold start it asks once it is (ShareIntentBridge).
        shareChannel?.invokeMethod("unreadable", null)
    }

    @Suppress("DEPRECATION")
    private fun streamsOf(intent: Intent): List<Uri> = when {
        intent.action == Intent.ACTION_SEND && Build.VERSION.SDK_INT >= 33 ->
            listOfNotNull(intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java))
        intent.action == Intent.ACTION_SEND -> listOfNotNull(intent.getParcelableExtra<Parcelable>(Intent.EXTRA_STREAM) as? Uri)
        Build.VERSION.SDK_INT >= 33 -> intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java).orEmpty().filterNotNull()
        else -> intent.getParcelableArrayListExtra<Parcelable>(Intent.EXTRA_STREAM).orEmpty().filterIsInstance<Uri>()
    }

    /** A content URI copied to cache/shared/<time>/<its name>; a file the app can read as it is; null if it can't be read. */
    private fun readable(uri: Uri): Uri? = try {
        when (uri.scheme?.lowercase()) {
            "content" -> if (uri.authority.orEmpty().startsWith(packageName)) null else copyToCache(uri)
            "file", null -> uri.takeIf { uri.path?.let { File(it).canRead() && !isOurs(File(it)) } == true }
            else -> null
        }
    } catch (error: Exception) {
        // A SecurityException (another app's private file, or a share whose permission has run out), a file that's gone.
        Log.w(TAG, "Couldn't read a shared file", error)
        null
    }

    /** PrintBot's own storage: another app must not get the customer to send a file of it to a shop. */
    private fun isOurs(file: File): Boolean {
        val path = file.canonicalFile
        return listOfNotNull(dataDirectory(), externalCacheDir, getExternalFilesDir(null)).any { path.startsWith(it.canonicalFile) }
    }

    private fun dataDirectory(): File? = filesDir.parentFile

    private fun copyToCache(uri: Uri): Uri {
        val name = runCatching { displayName(uri) }.getOrNull()?.replace('/', '_')?.takeIf { it.isNotBlank() && it != "." && it != ".." }
            ?: fallbackName(uri)
        val folder = File(cacheDir, "shared/${System.nanoTime()}").apply { mkdirs() }
        try {
            val target = File(folder, name)
            val input = contentResolver.openInputStream(uri) ?: throw FileNotFoundException("No stream for a shared file")
            input.use { source -> target.outputStream().use { copyLimited(source, it) } }
            return Uri.fromFile(target)
        } catch (error: Exception) {
            folder.deleteRecursively()
            throw error
        }
    }

    /** One byte over what PrintBot prints (150 MB, AppConfig.maxUploadMb) is enough for Flutter to say the file is too large. */
    private fun copyLimited(source: InputStream, target: OutputStream) {
        val buffer = ByteArray(64 * 1024)
        var left = 150L * 1024 * 1024 + 1
        while (left > 0) {
            val read = source.read(buffer, 0, minOf(buffer.size.toLong(), left).toInt())
            if (read < 0) return
            target.write(buffer, 0, read)
            left -= read
        }
    }

    /** "Shared file" with the extension of its type, so Flutter can still tell a PDF or a photo by its name. */
    private fun fallbackName(uri: Uri): String {
        val extension = runCatching { MimeTypeMap.getSingleton().getExtensionFromMimeType(contentResolver.getType(uri)) }.getOrNull()
        return if (extension.isNullOrBlank()) "Shared file" else "Shared file.$extension"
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

    private companion object {
        const val TAG = "PrintBotShare"
        const val SHARE_CHANNEL = "cloud.printbot.app/share"
        const val DEVICE_CHANNEL = "cloud.printbot.app/device"
        const val UPDATE_CHANNEL = "cloud.printbot.app/update"
        const val PRINT_CHANNEL = "cloud.printbot.app/print"
    }
}
