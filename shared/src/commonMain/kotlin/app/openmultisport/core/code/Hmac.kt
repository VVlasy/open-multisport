package app.openmultisport.core.code

import app.openmultisport.core.model.HmacAlgorithm

/** HMAC (RFC 2104) over the pure-Kotlin digests, so it also runs on watchOS. */
internal fun hmac(algorithm: HmacAlgorithm, key: ByteArray, message: ByteArray): ByteArray {
    val digest: Digest = when (algorithm) {
        HmacAlgorithm.SHA1 -> Sha1
        HmacAlgorithm.SHA256 -> Sha256
    }
    val block = ByteArray(digest.blockSize)
    val normalisedKey = if (key.size > digest.blockSize) digest.digest(key) else key
    normalisedKey.copyInto(block)

    val inner = ByteArray(digest.blockSize) { (block[it].toInt() xor 0x36).toByte() }
    val outer = ByteArray(digest.blockSize) { (block[it].toInt() xor 0x5C).toByte() }

    val innerHash = digest.digest(inner + message)
    return digest.digest(outer + innerHash)
}
