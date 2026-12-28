package cloud.printbot.app

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Its own class: other plugins declare FileProviders too, and Android merges providers by class name. */
class UpdateProvider : FileProvider()

/** Updating the app from Settings (lib/features/update/app_update.dart): Android's side. */
class AppUpdates(private val activity: Activity) : MethodChannel.MethodCallHandler {
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "info" -> result.success(mapOf("supported" to supported(), "abis" to Build.SUPPORTED_ABIS.toList()))
            "canInstall" -> result.success(canInstall())
            "openPermission" -> {
                val page = if (Build.VERSION.SDK_INT >= 26) Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES else Settings.ACTION_SECURITY_SETTINGS
                val intent = Intent(page)
                if (Build.VERSION.SDK_INT >= 26) intent.data = Uri.parse("package:${activity.packageName}")
                start(intent, result)
            }
            "install" -> {
                val apk = call.argument<String>("path")?.let(::File)
                // Only what this app downloaded itself.
                if (apk == null || !apk.isFile || apk.parentFile?.canonicalFile != File(activity.cacheDir, "updates").canonicalFile) {
                    return result.error("NO_FILE", "Not a downloaded update", null)
                }
                if (!isUpdate(apk)) {
                    apk.delete()
                    return result.error("NOT_PRINTBOT", "The download is not PrintBot", null)
                }
                val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", apk)
                start(Intent(Intent.ACTION_VIEW).setDataAndType(uri, "application/vnd.android.package-archive").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION), result)
            }
            else -> result.notImplemented()
        }
    }

    /**
     * PrintBot itself, not older. Android checks who signed it, but only against an installed app of the same name:
     * anything else would be offered as a new app, from PrintBot's own update button.
     */
    @Suppress("DEPRECATION")
    private fun isUpdate(apk: File): Boolean {
        val packages = activity.packageManager
        val offered = packages.getPackageArchiveInfo(apk.path, 0) ?: return false
        return offered.packageName == activity.packageName && offered.versionCode >= packages.getPackageInfo(activity.packageName, 0).versionCode
    }

    private fun start(intent: Intent, result: MethodChannel.Result) = try {
        activity.startActivity(intent)
        result.success(null)
    } catch (error: RuntimeException) {
        result.error("NOT_OPENED", error.message, null)
    }

    /** Builds for a store have no permission to install packages: there the store updates the app. */
    @Suppress("DEPRECATION")
    private fun supported(): Boolean =
        activity.packageManager.getPackageInfo(activity.packageName, PackageManager.GET_PERMISSIONS)
            .requestedPermissions.orEmpty().contains(Manifest.permission.REQUEST_INSTALL_PACKAGES)

    private fun canInstall(): Boolean = supported() && (Build.VERSION.SDK_INT < 26 || activity.packageManager.canRequestPackageInstalls())
}
