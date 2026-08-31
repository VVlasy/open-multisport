package app.openmultisport.core.code

import app.openmultisport.core.model.HmacAlgorithm

/**
 * HOTP (RFC 4226) and TOTP (RFC 6238).
 *
 * Present because a rotating check-in code is the most likely shape for the
 * real thing, and because a code derived from a seed is the only kind the watch
 * can produce with the phone out of range. Whether MultiSport actually works
 * this way is a question for the capture - see docs/SNIFFING.md section 6.
 */
object Totp {
    fun hotp(
        secret: ByteArray,
        counter: Long,
        digits: Int = 6,
        algorithm: HmacAlgorithm = HmacAlgorithm.SHA1,
    ): String {
        require(digits in 1..9) { "digits must be 1..9, was $digits" }
        val message = ByteArray(8) { index -> ((counter ushr (56 - 8 * index)) and 0xFF).toByte() }
        val mac = hmac(algorithm, secret, message)

        // Dynamic truncation, RFC 4226 section 5.3.
        val offset = mac[mac.size - 1].toInt() and 0x0F
        val binary = ((mac[offset].toInt() and 0x7F) shl 24) or
            ((mac[offset + 1].toInt() and 0xFF) shl 16) or
            ((mac[offset + 2].toInt() and 0xFF) shl 8) or
            (mac[offset + 3].toInt() and 0xFF)

        var modulus = 1
        repeat(digits) { modulus *= 10 }
        return (binary % modulus).toString().padStart(digits, '0')
    }

    fun totp(
        secret: ByteArray,
        epochSeconds: Long,
        periodSeconds: Int = 30,
        digits: Int = 6,
        algorithm: HmacAlgorithm = HmacAlgorithm.SHA1,
    ): String {
        require(periodSeconds > 0) { "period must be positive, was $periodSeconds" }
        return hotp(secret, epochSeconds / periodSeconds, digits, algorithm)
    }

    /** Seconds until the current step ends - what the countdown ring shows. */
    fun secondsRemaining(epochSeconds: Long, periodSeconds: Int): Int {
        require(periodSeconds > 0) { "period must be positive, was $periodSeconds" }
        return (periodSeconds - (epochSeconds % periodSeconds)).toInt()
    }
}
