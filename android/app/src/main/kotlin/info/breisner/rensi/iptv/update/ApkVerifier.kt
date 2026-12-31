package info.breisner.rensi.iptv.update

import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import java.security.MessageDigest

/** Is this APK the same app, signed with the same key as the installed one? */
object ApkVerifier {
    fun verify(context: Context, path: String): Map<String, Any?> {
        val pm = context.packageManager
        val apk = pm.getPackageArchiveInfo(path, flags())
            ?: return mapOf("readable" to false)
        val mine = pm.getPackageInfo(context.packageName, flags())
        val theirs = signers(apk).ifEmpty { signersFallback(pm, path) }
        return mapOf(
            "readable" to true,
            "samePackage" to (apk.packageName == context.packageName),
            // Some Android versions do not report the signers of a loose file:
            // null then means "unknown", which callers must treat as a failure.
            "sameSignature" to
                if (theirs.isEmpty()) null else theirs.any { it in signers(mine) },
            "versionName" to apk.versionName,
            "versionCode" to codeOf(apk),
            "installedVersionCode" to codeOf(mine),
        )
    }

    /** Same package, a signer in common, and not a downgrade. */
    fun isUpdateOfThisApp(context: Context, path: String): Boolean {
        val facts = verify(context, path)
        return facts["samePackage"] == true &&
            facts["sameSignature"] == true &&
            (facts["versionCode"] as Long) >= (facts["installedVersionCode"] as Long)
    }

    /** Android 9 and 10 can leave signingInfo empty for a file not installed. */
    @Suppress("DEPRECATION")
    private fun signersFallback(pm: PackageManager, path: String): Set<String> =
        pm.getPackageArchiveInfo(path, PackageManager.GET_SIGNATURES)
            ?.signatures.orEmpty().filterNotNull()
            .map { sha256(it.toByteArray()) }.toSet()

    /** SHA-256 of the certificates [info] can prove, including rotated keys. */
    fun signers(info: PackageInfo): Set<String> {
        val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val signing = info.signingInfo
            when {
                signing == null -> null
                signing.hasMultipleSigners() -> signing.apkContentsSigners
                else -> signing.signingCertificateHistory
            }
        } else {
            @Suppress("DEPRECATION")
            info.signatures
        }
        return signatures.orEmpty().filterNotNull().map { sha256(it.toByteArray()) }.toSet()
    }

    @Suppress("DEPRECATION")
    fun flags(): Int = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
        PackageManager.GET_SIGNING_CERTIFICATES
    } else {
        PackageManager.GET_SIGNATURES
    }

    fun codeOf(info: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            info.versionCode.toLong()
        }

    private fun sha256(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(bytes)
            .joinToString("") { "%02x".format(it) }
}
