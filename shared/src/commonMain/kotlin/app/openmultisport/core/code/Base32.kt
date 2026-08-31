package app.openmultisport.core.code

/** RFC 4648 base32, the usual encoding for a shared OTP secret. */
internal object Base32 {
    private const val ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"

    fun decode(encoded: String): ByteArray {
        val cleaned = encoded.trim().trimEnd('=').replace(" ", "").uppercase()
        if (cleaned.isEmpty()) return ByteArray(0)

        val out = ArrayList<Byte>(cleaned.length * 5 / 8)
        var buffer = 0
        var bitsHeld = 0
        for (character in cleaned) {
            val value = ALPHABET.indexOf(character)
            require(value >= 0) { "not a base32 character: '$character'" }
            buffer = (buffer shl 5) or value
            bitsHeld += 5
            if (bitsHeld >= 8) {
                bitsHeld -= 8
                out.add(((buffer ushr bitsHeld) and 0xFF).toByte())
            }
        }
        return out.toByteArray()
    }

    fun encode(bytes: ByteArray): String {
        if (bytes.isEmpty()) return ""
        val out = StringBuilder()
        var buffer = 0
        var bitsHeld = 0
        for (byte in bytes) {
            buffer = (buffer shl 8) or (byte.toInt() and 0xFF)
            bitsHeld += 8
            while (bitsHeld >= 5) {
                bitsHeld -= 5
                out.append(ALPHABET[(buffer ushr bitsHeld) and 0x1F])
            }
        }
        if (bitsHeld > 0) out.append(ALPHABET[(buffer shl (5 - bitsHeld)) and 0x1F])
        while (out.length % 8 != 0) out.append('=')
        return out.toString()
    }
}
