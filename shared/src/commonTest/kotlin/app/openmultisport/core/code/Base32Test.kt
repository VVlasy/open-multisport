package app.openmultisport.core.code

import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith

class Base32Test {

    private val rfc4648 = listOf(
        "" to "",
        "f" to "MY======",
        "fo" to "MZXQ====",
        "foo" to "MZXW6===",
        "foob" to "MZXW6YQ=",
        "fooba" to "MZXW6YTB",
        "foobar" to "MZXW6YTBOI======",
    )

    @Test
    fun decodesRfc4648Vectors() {
        rfc4648.forEach { (plain, encoded) ->
            assertContentEquals(plain.ascii(), Base32.decode(encoded), "decoding $encoded")
        }
    }

    @Test
    fun encodesRfc4648Vectors() {
        rfc4648.forEach { (plain, encoded) ->
            assertEquals(encoded, Base32.encode(plain.ascii()), "encoding $plain")
        }
    }

    @Test
    fun toleratesLowercaseSpacesAndMissingPadding() {
        assertContentEquals("foobar".ascii(), Base32.decode("mzxw6ytboi"))
        assertContentEquals("foobar".ascii(), Base32.decode("MZXW 6YTB OI"))
    }

    @Test
    fun rejectsCharactersOutsideTheAlphabet() {
        assertFailsWith<IllegalArgumentException> { Base32.decode("MZXW6YTB!!") }
    }
}
