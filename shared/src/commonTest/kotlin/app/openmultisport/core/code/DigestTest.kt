package app.openmultisport.core.code

import app.openmultisport.core.model.HmacAlgorithm
import kotlin.test.Test
import kotlin.test.assertEquals

/**
 * Published test vectors for the hand-written digests. If these pass, the
 * offline code derivation on the watch produces the same digits the server
 * would - which is the whole basis for the watch working without the phone.
 */
class DigestTest {

    @Test
    fun sha1MatchesKnownVectors() {
        assertEquals("da39a3ee5e6b4b0d3255bfef95601890afd80709", Sha1.digest("".ascii()).toHex())
        assertEquals("a9993e364706816aba3e25717850c26c9cd0d89d", Sha1.digest("abc".ascii()).toHex())
        // 56 bytes: forces a second padding block.
        assertEquals(
            "84983e441c3bd26ebaae4aa1f95129e5e54670f1",
            Sha1.digest("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".ascii()).toHex(),
        )
        assertEquals(
            "34aa973cd4c4daa4f61eeb2bdbad27316534016f",
            Sha1.digest(ByteArray(1_000_000) { 'a'.code.toByte() }).toHex(),
        )
    }

    @Test
    fun sha256MatchesKnownVectors() {
        assertEquals(
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
            Sha256.digest("".ascii()).toHex(),
        )
        assertEquals(
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            Sha256.digest("abc".ascii()).toHex(),
        )
        assertEquals(
            "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1",
            Sha256.digest("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".ascii()).toHex(),
        )
    }

    @Test
    fun hmacMatchesRfc4231() {
        // RFC 4231 test case 1.
        val key = ByteArray(20) { 0x0b }
        assertEquals(
            "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7",
            hmac(HmacAlgorithm.SHA256, key, "Hi There".ascii()).toHex(),
        )
        // RFC 2202 test case 1 for HMAC-SHA-1.
        assertEquals(
            "b617318655057264e28bc0b6fb378c8ef146be00",
            hmac(HmacAlgorithm.SHA1, key, "Hi There".ascii()).toHex(),
        )
    }

    @Test
    fun hmacHandlesKeysLongerThanTheBlock() {
        // RFC 4231 test case 6: a 131-byte key must be hashed down first.
        val key = ByteArray(131) { 0xaa.toByte() }
        assertEquals(
            "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54",
            hmac(HmacAlgorithm.SHA256, key, "Test Using Larger Than Block-Size Key - Hash Key First".ascii()).toHex(),
        )
    }
}
