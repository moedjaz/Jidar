package com.jidar.jidar

import android.app.NotificationChannel
import android.content.BroadcastReceiver
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.app.Notification
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.view.WindowManager
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import java.security.MessageDigest
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Jidar's Android platform bridge (`jidar/android`):
 * - BiometricPrompt + Android Keystore (StrongBox where available) for the
 *   biometric unlock secret. The secret itself is encrypted by a hardware-backed
 *   key that requires biometric authentication for every use.
 * - FLAG_SECURE on the vault window.
 * - Local expiry notifications.
 * - "Save to Jidar" share target.
 */
class MainActivity : FlutterFragmentActivity() {
    private val channelName = "jidar/android"
    private val prefsName = "jidar_biometric"
    private val notificationChannelId = "jidar_expiry"
    private var channel: MethodChannel? = null
    private var pendingResult: MethodChannel.Result? = null
    private var pendingSecret: ByteArray? = null
    private var pendingVaultKey: String? = null
    private var lastSharedText: String? = null
    private var pickerStartedAt = 0L

    /// Screen-off always locks the vault, even when a system file picker is
    /// covering the activity (which pauses it without meaning to background it).
    private val screenReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == Intent.ACTION_SCREEN_OFF) {
                runOnUiThread { channel?.invokeMethod("nativeEvent", "screenOff") }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE,
        )
        registerReceiver(screenReceiver, IntentFilter(Intent.ACTION_SCREEN_OFF))
        extractSharedText(intent)
    }

    override fun onDestroy() {
        try {
            unregisterReceiver(screenReceiver)
        } catch (_: Exception) {
        }
        super.onDestroy()
    }

    /// Home or app switching leaves the task; the picker's own launch is the
    /// only user-leave allowed while the vault stays unlocked.
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (SystemClock.elapsedRealtime() - pickerStartedAt > 3000L) {
            channel?.invokeMethod("nativeEvent", "userLeft")
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        extractSharedText(intent)
        val text = lastSharedText
        if (text != null) {
            lastSharedText = null
            channel?.invokeMethod("sharedText", text)
        }
    }

    private fun extractSharedText(intent: Intent?) {
        if (intent?.action == Intent.ACTION_SEND) {
            val text = intent.getStringExtra(Intent.EXTRA_TEXT)
            if (!text.isNullOrBlank()) {
                lastSharedText = text.trim()
            }
        }
    }

    private fun prefs() = getSharedPreferences(prefsName, Context.MODE_PRIVATE)

    private fun keyStore(): KeyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        channel = methodChannel
        methodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "biometricAvailable" -> result.success(biometricAvailable())
                "biometricHasKey" -> result.success(
                    prefs().contains(storedKeyName(call.argument<String>("vaultKey") ?: "")),
                )
                "biometricEnroll" -> enrollBiometric(
                    call.argument<ByteArray>("secret") ?: ByteArray(0),
                    call.argument<String>("vaultKey") ?: "",
                    result,
                )
                "biometricUnlock" -> unlockBiometric(call.argument<String>("vaultKey") ?: "", result)
                "biometricRemove" -> {
                    removeBiometric(call.argument<String>("vaultKey") ?: "")
                    result.success(null)
                }
                "notify" -> {
                    notify(
                        call.argument<String>("title") ?: "Jidar",
                        call.argument<String>("body") ?: "",
                    )
                    result.success(null)
                }
                "requestNotificationPermission" -> {
                    requestNotificationPermission()
                    result.success(null)
                }
                "pickerStarted" -> {
                    pickerStartedAt = SystemClock.elapsedRealtime()
                    result.success(null)
                }
                "takeSharedText" -> {
                    val text = lastSharedText
                    lastSharedText = null
                    result.success(text)
                }
                "openFile" -> result.success(
                    openFile(
                        call.argument<String>("path") ?: "",
                        call.argument<String>("mimeType") ?: "",
                    ),
                )
                "openExternalUrl" -> result.success(
                    openExternalUrl(call.argument<String>("url") ?: ""),
                )
                else -> result.notImplemented()
            }
        }
    }

    /// Both the prefs key and the Keystore alias are derived per vault, so two
    /// vaults never share or delete each other's key material.
    private fun sha256Hex(value: String): String =
        MessageDigest.getInstance("SHA-256")
            .digest(value.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }

    private fun storedKeyName(vaultKey: String) = "bio_" + sha256Hex(vaultKey).take(32)

    private fun vaultKeyAlias(vaultKey: String) = "jidar_bio_v1_" + sha256Hex(vaultKey).take(24)

    private fun biometricAvailable(): Boolean =
        BiometricManager.from(this).canAuthenticate(
            BiometricManager.Authenticators.BIOMETRIC_STRONG,
        ) == BiometricManager.BIOMETRIC_SUCCESS

    private fun strongBoxAvailable(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return false
        return packageManager.hasSystemFeature("android.hardware.strongbox_keystore")
    }

    private fun getOrCreateKey(vaultKey: String): SecretKey {
        val alias = vaultKeyAlias(vaultKey)
        val store = keyStore()
        (store.getEntry(alias, null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        val generator =
            KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        val builder = KeyGenParameterSpec.Builder(
            alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setUserAuthenticationRequired(true)
            .setInvalidatedByBiometricEnrollment(true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            builder.setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
        }
        if (strongBoxAvailable()) {
            try {
                builder.setIsStrongBoxBacked(true)
                generator.init(builder.build())
                return generator.generateKey()
            } catch (_: Exception) {
                // StrongBox unavailable for this key type: fall back to TEE-backed keystore.
                val fallback = KeyGenParameterSpec.Builder(
                    alias,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
                )
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .setUserAuthenticationRequired(true)
                    .setInvalidatedByBiometricEnrollment(true)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    fallback.setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
                }
                generator.init(fallback.build())
                return generator.generateKey()
            }
        }
        generator.init(builder.build())
        return generator.generateKey()
    }

    private fun promptInfo(title: String): BiometricPrompt.PromptInfo =
        BiometricPrompt.PromptInfo.Builder()
            .setTitle(title)
            .setSubtitle("Unlock this vault with your fingerprint or face")
            .setNegativeButtonText("Use passphrase")
            .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
            .build()

    private fun wipe(bytes: ByteArray?) {
        bytes?.fill(0)
    }

    private fun enrollBiometric(secret: ByteArray, vaultKey: String, result: MethodChannel.Result) {
        if (!biometricAvailable() || secret.size != 32) {
            wipe(secret)
            result.success(false)
            return
        }
        try {
            val key = getOrCreateKey(vaultKey)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, key)
            pendingResult = result
            pendingSecret = secret
            pendingVaultKey = vaultKey
            val prompt = BiometricPrompt(
                this,
                ContextCompat.getMainExecutor(this),
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(authResult: BiometricPrompt.AuthenticationResult) {
                        val pending = pendingSecret
                        try {
                            val c = authResult.cryptoObject?.cipher ?: cipher
                            val encrypted = c.doFinal(pending ?: ByteArray(0))
                            val payload = Base64.getEncoder().encodeToString(c.iv + encrypted)
                            prefs().edit().putString(storedKeyName(vaultKey), payload).apply()
                            pendingResult?.success(true)
                        } catch (_: Exception) {
                            pendingResult?.success(false)
                        }
                        wipe(pending)
                        pendingResult = null
                        pendingSecret = null
                    }

                    override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                        wipe(pendingSecret)
                        pendingResult?.success(false)
                        pendingResult = null
                        pendingSecret = null
                    }
                },
            )
            prompt.authenticate(promptInfo("Enable biometric unlock"), BiometricPrompt.CryptoObject(cipher))
        } catch (_: Exception) {
            wipe(secret)
            result.success(false)
        }
    }

    private fun unlockBiometric(vaultKey: String, result: MethodChannel.Result) {
        val payload = prefs().getString(storedKeyName(vaultKey), null)
        if (payload == null) {
            result.success(null)
            return
        }
        try {
            val raw = Base64.getDecoder().decode(payload)
            if (raw.size < 14) {
                result.success(null)
                return
            }
            val iv = raw.copyOfRange(0, 12)
            val ciphertext = raw.copyOfRange(12, raw.size)
            val key = (keyStore().getEntry(vaultKeyAlias(vaultKey), null) as? KeyStore.SecretKeyEntry)?.secretKey
            if (key == null) {
                removeBiometric(vaultKey)
                result.success(null)
                return
            }
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv))
            pendingResult = result
            val prompt = BiometricPrompt(
                this,
                ContextCompat.getMainExecutor(this),
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(authResult: BiometricPrompt.AuthenticationResult) {
                        try {
                            val c = authResult.cryptoObject?.cipher ?: cipher
                            val plain = c.doFinal(ciphertext)
                            if (plain.size == 32) {
                                pendingResult?.success(plain)
                            } else {
                                wipe(plain)
                                pendingResult?.success(null)
                            }
                        } catch (_: Exception) {
                            pendingResult?.success(null)
                        }
                        pendingResult = null
                    }

                    override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                        pendingResult?.success(null)
                        pendingResult = null
                    }
                },
            )
            prompt.authenticate(promptInfo("Unlock Jidar"), BiometricPrompt.CryptoObject(cipher))
        } catch (_: KeyPermanentlyInvalidatedException) {
            // Biometric enrolment changed: drop the stale key so the passphrase is used.
            removeBiometric(vaultKey)
            result.success(null)
        } catch (_: Exception) {
            result.success(null)
        }
    }

    /// Hands an http/https link to the system browser.
    private fun openExternalUrl(url: String): Boolean {
        return try {
            val uri = Uri.parse(url)
            val scheme = uri.scheme?.lowercase()
            if (scheme != "http" && scheme != "https") return false
            val intent = Intent(Intent.ACTION_VIEW, uri).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    /// Opens a decrypted playback temp file with the user's default video app.
    /// Only files inside this app's cache directory are shared.
    private fun openFile(path: String, mimeType: String): Boolean {
        return try {
            val canonicalCache = cacheDir.canonicalFile
            val canonical = File(path).canonicalFile
            if (!canonical.path.startsWith(canonicalCache.path + File.separator) || !canonical.exists()) {
                return false
            }
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", canonical)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mimeType.ifBlank { "application/octet-stream" })
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun removeBiometric(vaultKey: String) {
        prefs().edit().remove(storedKeyName(vaultKey)).apply()
        try {
            keyStore().deleteEntry(vaultKeyAlias(vaultKey))
        } catch (_: Exception) {
        }
    }

    private fun notify(title: String, body: String) {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                notificationChannelId,
                "Expiry reminders",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = "Local reminders for documents and secrets that expire soon"
                lockscreenVisibility = Notification.VISIBILITY_SECRET
            }
            manager.createNotificationChannel(channel)
        }
        val intent = Intent(this, MainActivity::class.java)
        val pending = PendingIntent.getActivity(
            this,
            0,
            intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val notification = NotificationCompat.Builder(this, notificationChannelId)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(body)
            .setAutoCancel(true)
            .setContentIntent(pending)
            // Never show reminder content on the lock screen or mirrored displays,
            // and never let a notification service sync it off the device.
            .setVisibility(NotificationCompat.VISIBILITY_SECRET)
            .setLocalOnly(true)
            .build()
        try {
            manager.notify(1001, notification)
        } catch (_: SecurityException) {
            // Notification permission not granted; ignore quietly.
        }
    }

    private fun requestNotificationPermission() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) !=
                android.content.pm.PackageManager.PERMISSION_GRANTED
            ) {
                requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 5001)
            }
        }
    }
}
