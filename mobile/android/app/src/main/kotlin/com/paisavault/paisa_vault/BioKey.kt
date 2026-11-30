package com.paisavault.paisa_vault

import android.content.Context
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import io.flutter.plugin.common.MethodChannel
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.spec.MGF1ParameterSpec
import java.security.spec.X509EncodedKeySpec
import javax.crypto.Cipher
import javax.crypto.spec.OAEPParameterSpec
import javax.crypto.spec.PSource

/**
 * The biometric copy of the vault key, locked by the Android Keystore.
 *
 * An RSA key pair lives in the Keystore. The private key can be used only right after a strong
 * biometric (fingerprint or face), once per use, and it is invalidated when a new fingerprint or
 * face is enrolled. The vault key is encrypted with the public key (no prompt needed to save)
 * and kept as a blob. Decrypting needs the private key, so the phone asks for the biometric.
 */
class BioKey(private val activity: FragmentActivity) {
    private val alias = "pv_vault_bio_rsa"
    private val prefs = activity.getSharedPreferences("pv_bio", Context.MODE_PRIVATE)
    private val transform = "RSA/ECB/OAEPWithSHA-256AndMGF1Padding"
    private val oaep = OAEPParameterSpec("SHA-256", "MGF1", MGF1ParameterSpec.SHA1, PSource.PSpecified.DEFAULT)

    private fun keystore(): KeyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    fun exists(): Boolean = prefs.contains("blob") && keystore().containsAlias(alias)

    fun delete() {
        prefs.edit().remove("blob").apply()
        val ks = keystore()
        if (ks.containsAlias(alias)) ks.deleteEntry(alias)
    }

    /** Throws when the phone has no strong biometric enrolled. */
    fun save(key: ByteArray) {
        val can = BiometricManager.from(activity)
            .canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG)
        if (can != BiometricManager.BIOMETRIC_SUCCESS) throw IllegalStateException("no biometric")
        delete()
        val spec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_DECRYPT)
            .setKeySize(2048)
            .setDigests(KeyProperties.DIGEST_SHA256, KeyProperties.DIGEST_SHA1)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_RSA_OAEP)
            .setUserAuthenticationRequired(true)
            .setInvalidatedByBiometricEnrollment(true)
            .apply {
                if (Build.VERSION.SDK_INT >= 30) {
                    setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
                } else {
                    @Suppress("DEPRECATION")
                    setUserAuthenticationValidityDurationSeconds(-1)
                }
            }
            .build()
        val pair = KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_RSA, "AndroidKeyStore")
            .apply { initialize(spec) }
            .generateKeyPair()
        // A copy of the public key outside the Keystore, so encrypting needs no prompt.
        val pub = KeyFactory.getInstance("RSA").generatePublic(X509EncodedKeySpec(pair.public.encoded))
        val cipher = Cipher.getInstance(transform)
        cipher.init(Cipher.ENCRYPT_MODE, pub, oaep)
        prefs.edit().putString("blob", Base64.encodeToString(cipher.doFinal(key), Base64.NO_WRAP)).apply()
    }

    /** Asks for the biometric, then returns the vault key (base64), or null if it was refused. */
    fun read(reason: String, result: MethodChannel.Result) {
        val blob = prefs.getString("blob", null)
        if (blob == null) {
            result.success(null)
            return
        }
        val cipher: Cipher
        try {
            val priv = keystore().getKey(alias, null) as? PrivateKey
            if (priv == null) {
                delete()
                result.success(null)
                return
            }
            cipher = Cipher.getInstance(transform)
            cipher.init(Cipher.DECRYPT_MODE, priv, oaep)
        } catch (e: KeyPermanentlyInvalidatedException) {
            // A new fingerprint or face was added: the key is useless by design. PIN still works.
            delete()
            result.success(null)
            return
        } catch (e: Exception) {
            result.success(null)
            return
        }
        var answered = false
        fun answer(v: String?) {
            if (!answered) {
                answered = true
                result.success(v)
            }
        }
        activity.runOnUiThread {
            val prompt = BiometricPrompt(
                activity,
                ContextCompat.getMainExecutor(activity),
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(r: BiometricPrompt.AuthenticationResult) {
                        try {
                            val c = r.cryptoObject?.cipher
                            answer(
                                if (c == null) null
                                else Base64.encodeToString(c.doFinal(Base64.decode(blob, Base64.NO_WRAP)), Base64.NO_WRAP)
                            )
                        } catch (e: Exception) {
                            answer(null)
                        }
                    }

                    override fun onAuthenticationError(code: Int, msg: CharSequence) = answer(null)
                },
            )
            val info = BiometricPrompt.PromptInfo.Builder()
                .setTitle(reason)
                .setNegativeButtonText("Use PIN")
                .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
                .build()
            prompt.authenticate(info, BiometricPrompt.CryptoObject(cipher))
        }
    }
}
