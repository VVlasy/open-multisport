package app.openmultisport.core.code

import kotlin.test.Test
import kotlin.test.assertEquals

/**
 * Pins [Aes] to published AES-256 vectors. The CBC path always adds a PKCS#7
 * block, so a single-block input yields two blocks: the first is the raw
 * cipher output (IV = 0), which lets us check the FIPS-197 known-answer
 * through the public API.
 */
class AesTest {

    @Test
    fun fips197Aes256SingleBlock() {
        val key = ByteArray(32) { it.toByte() } // 00 01 .. 1f
        val plaintext = hexToBytes("00112233445566778899aabbccddeeff")
        val iv = ByteArray(16) // zero IV: first CBC block == AES(plaintext)
        val out = Aes.cbcEncryptPkcs7(plaintext, key, iv)
        assertEquals("8ea2b7ca516745bfeafc49904b496089", out.copyOfRange(0, 16).toHex())
    }

    @Test
    fun cbcChainsTwoBlocks() {
        val key = hexToBytes("000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f")
        val iv = hexToBytes("0f0e0d0c0b0a09080706050403020100")
        val input = ByteArray(32) { it.toByte() } // 00 01 .. 1f
        // OpenSSL `aes-256-cbc -nopad` over the same 32 bytes. Our output pads a
        // third block on top, so compare only the two chained blocks.
        val expected = "e2e0f32d838289bdd02141678f4923f55121edd5acbafa2e8575466cd61abceb"
        val out = Aes.cbcEncryptPkcs7(input, key, iv)
        assertEquals(expected, out.copyOfRange(0, 32).toHex())
    }

    @Test
    fun pkcs7AddsFullBlockWhenAligned() {
        val key = ByteArray(32) { it.toByte() }
        val iv = ByteArray(16)
        // 16-byte (aligned) input -> 32-byte output: a full padding block added.
        assertEquals(32, Aes.cbcEncryptPkcs7(ByteArray(16), key, iv).size)
        // 40-byte input -> 48 bytes (8 bytes of padding).
        assertEquals(48, Aes.cbcEncryptPkcs7(ByteArray(40), key, iv).size)
    }
}
