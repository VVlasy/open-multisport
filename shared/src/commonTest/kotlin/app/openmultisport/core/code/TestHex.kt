package app.openmultisport.core.code

internal fun ByteArray.toHex(): String = joinToString("") { byte ->
    val value = byte.toInt() and 0xFF
    "0123456789abcdef"[value ushr 4].toString() + "0123456789abcdef"[value and 0x0F]
}

internal fun String.ascii(): ByteArray = encodeToByteArray()

internal fun hexToBytes(hex: String): ByteArray =
    ByteArray(hex.length / 2) { hex.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
