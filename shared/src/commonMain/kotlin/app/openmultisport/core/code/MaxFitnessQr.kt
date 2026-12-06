package app.openmultisport.core.code

import kotlin.random.Random

/**
 * The My Max Fitness member QR, reimplemented from the official app
 * (`com.datlink.mymaxfitness`, `QR.tsx`), written against the handoff in
 * docs/MAXFITNESS.md.
 *
 * The displayed entry QR is an AES-256-CBC-encrypted, time-stamped token built
 * entirely on the device - no endpoint - so it works offline and the watch can
 * render it, exactly like MultiSport's [VisitCode]. The gym's reader decrypts
 * it server-side with the shared app key.
 *
 * The payload is `{"memberId":<id>,"time":<serverEpochMillis>}`. Encryption
 * reproduces the app's two quirks byte-for-byte, because the Membex reader
 * validates against them:
 *
 *  1. a **manual pre-pad** (`pad = 16 - len%16`, that byte repeated `pad` times)
 *     applied before encryption, which already block-aligns the plaintext;
 *  2. CryptoJS then adds its **own** PKCS#7 layer on top - so a block-aligned
 *     input gains a further full block of `0x10`s. [Aes.cbcEncryptPkcs7] does
 *     that PKCS#7 step.
 *
 * The QR value is `Base64( IV(16) ‖ ciphertext )`. Everything here is pure and
 * synchronous; the IV is random per token (its secrecy is irrelevant - the
 * scheme's only secret is the shared app key).
 */
object MaxFitnessQr {

    /**
     * The 32-char app key shipped in every Max Fitness install, used directly
     * as UTF-8 bytes (→ AES-256). It is a shared "public app" secret, not a
     * per-user one; see the security notes in docs/MAXFITNESS.md.
     */
    private const val PUBLIC_APP_KEY = "a8F@3k!5Lm*1N#2q\$r7T%4jP^6dZ&0wx"

    private val KEY_BYTES: ByteArray = PUBLIC_APP_KEY.encodeToByteArray()

    private val NUMERIC = Regex("^-?\\d+$")

    /**
     * The QR string for [memberId] at [timeMillis] (server-aligned epoch
     * millis). A fresh random IV each call, matching the app, which rotates the
     * code on a timer.
     */
    fun buildMemberQrValue(memberId: String, timeMillis: Long): String =
        encryptData(payloadJson(memberId, timeMillis), KEY_BYTES, Random.nextBytes(16))

    /**
     * `{"memberId":<id>,"time":<millis>}` spelt exactly as `JSON.stringify`
     * would: a numeric id is a bare number, anything else is a quoted string.
     */
    internal fun payloadJson(memberId: String, timeMillis: Long): String {
        val id = if (NUMERIC.matches(memberId)) memberId else "\"${jsonEscape(memberId)}\""
        return "{\"memberId\":$id,\"time\":$timeMillis}"
    }

    /**
     * Faithful port of the app's `encryptData`: manual pre-pad, then
     * AES-256-CBC with CryptoJS's own PKCS#7, IV prepended, Base64.
     *
     * [iv] is injectable so the vector tests can pin the output; production
     * callers use [buildMemberQrValue], which supplies a random one.
     */
    internal fun encryptData(json: String, key: ByteArray, iv: ByteArray): String {
        val plaintext = json.encodeToByteArray()
        val pad = 16 - (plaintext.size % 16) // 1..16; block-aligns the plaintext
        val prePadded = ByteArray(plaintext.size + pad)
        plaintext.copyInto(prePadded)
        for (i in plaintext.size until prePadded.size) prePadded[i] = pad.toByte()

        // CryptoJS applies a second PKCS#7 layer here (a full block on aligned input).
        val ciphertext = Aes.cbcEncryptPkcs7(prePadded, key, iv)

        val combined = ByteArray(iv.size + ciphertext.size)
        iv.copyInto(combined)
        ciphertext.copyInto(combined, iv.size)
        return base64(combined)
    }

    private fun jsonEscape(s: String): String = buildString {
        for (c in s) when (c) {
            '"' -> append("\\\"")
            '\\' -> append("\\\\")
            else -> append(c)
        }
    }

    private const val B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

    /** Standard Base64 with `=` padding. */
    private fun base64(data: ByteArray): String = buildString {
        var i = 0
        while (i + 3 <= data.size) {
            val n = ((data[i].toInt() and 0xFF) shl 16) or
                ((data[i + 1].toInt() and 0xFF) shl 8) or
                (data[i + 2].toInt() and 0xFF)
            append(B64[(n ushr 18) and 0x3F]); append(B64[(n ushr 12) and 0x3F])
            append(B64[(n ushr 6) and 0x3F]); append(B64[n and 0x3F])
            i += 3
        }
        when (data.size - i) {
            1 -> {
                val n = (data[i].toInt() and 0xFF) shl 16
                append(B64[(n ushr 18) and 0x3F]); append(B64[(n ushr 12) and 0x3F])
                append("==")
            }
            2 -> {
                val n = ((data[i].toInt() and 0xFF) shl 16) or ((data[i + 1].toInt() and 0xFF) shl 8)
                append(B64[(n ushr 18) and 0x3F]); append(B64[(n ushr 12) and 0x3F])
                append(B64[(n ushr 6) and 0x3F]); append('=')
            }
        }
    }
}
