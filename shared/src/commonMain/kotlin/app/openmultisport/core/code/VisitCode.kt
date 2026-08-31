package app.openmultisport.core.code

import app.openmultisport.core.model.CheckInCredential

/**
 * MultiSport's on-device visit-code generator, reimplemented from the official
 * Android app (`Bsi.App.Mobile.MyCard.VisitCodeGenerator`).
 *
 * The check-in QR is a plain string, regenerated every second:
 *
 *     <windId2><cardServiceId> . <counter> . <guid48> . <cc6> . <flag> . <sig> :
 *
 * where
 *  - `counter`  = whole seconds on the .NET tick clock (epoch 0001-01-01 UTC),
 *                 i.e. Unix seconds plus [NET_EPOCH_OFFSET_SECONDS];
 *  - `guid48`   = the 16 bytes of the installation GUID (in .NET
 *                 `Guid.ToByteArray()` order) as zero-padded decimal triplets;
 *  - `cc6`      = the country code's chars as decimal triplets (`cz` -> 099122);
 *  - `flag`     = 1 when the counter came from a trusted (server) clock, else 0;
 *  - `sig`      = Base64 of [calculateSecret]'s output, itself triplet-encoded.
 *
 * There is no keyed hash and no shared secret: `sig` is the GUID XORed with the
 * timestamp, and the GUID is already present in `guid48`. The rotation is
 * cosmetic. Everything here is pure and synchronous - the watch calls
 * [generate] once a second with only a clock.
 */
object VisitCode {

    /** Seconds between the .NET tick epoch (0001-01-01) and the Unix epoch. */
    const val NET_EPOCH_OFFSET_SECONDS: Long = 62_135_596_800L

    /** .NET ticks per second (100-ns ticks): `DateTime.Ticks / this` is seconds. */
    private const val TICKS_PER_SECOND: Long = 10_000_000L

    /** The `counter` field: whole seconds on the .NET clock for [nowMillis]. */
    fun counterFor(nowMillis: Long): Long = nowMillis / 1000L + NET_EPOCH_OFFSET_SECONDS

    /**
     * Build the full QR payload for [credential] at [nowMillis].
     *
     * [serverTime] records whether [nowMillis] came from a trusted clock; it
     * only sets the `flag` field and does not change the code's validity.
     */
    fun generate(
        credential: CheckInCredential.Multisport,
        nowMillis: Long,
        serverTime: Boolean = false,
    ): String = generate(
        cardServiceId = credential.cardServiceId,
        installationId = credential.installationId,
        countryCode = credential.countryCode,
        countryWindId = credential.countryWindId,
        nowMillis = nowMillis,
        serverTime = serverTime,
    )

    fun generate(
        cardServiceId: Int,
        installationId: String,
        countryCode: String,
        countryWindId: Int,
        nowMillis: Long,
        serverTime: Boolean,
    ): String {
        val counter = counterFor(nowMillis)
        val guid = netGuidBytes(installationId)
        val secret = calculateSecret(guid, counter)
        val flag = if (serverTime) 1 else 0
        return buildString {
            append(twoDigits(countryWindId))
            append(cardServiceId)
            append('.')
            append(counter)
            append('.')
            append(tripletsOfBytes(guid))
            append('.')
            append(tripletsOfString(countryCode))
            append('.')
            append(flag)
            append('.')
            append(tripletsOfString(base64(secret)))
            append(':')
        }
    }

    /**
     * `D` = the installation GUID with each of its two 8-byte halves XORed with
     * the little-endian bytes of `counter * TICKS_PER_SECOND`.
     */
    fun calculateSecret(guid: ByteArray, counter: Long): ByteArray {
        require(guid.size == 16) { "installation GUID must be 16 bytes" }
        val n = counter * TICKS_PER_SECOND
        val nb = ByteArray(8) { i -> (n ushr (8 * i)).toByte() } // little-endian
        val out = guid.copyOf()
        for (half in 0 until 2) {
            for (j in 0 until 8) {
                out[half * 8 + j] = (out[half * 8 + j].toInt() xor nb[j].toInt()).toByte()
            }
        }
        return out
    }

    /**
     * The 16 bytes of a GUID string in .NET `Guid.ToByteArray()` order: the
     * first three groups are little-endian, the last eight bytes are as-is.
     */
    fun netGuidBytes(uuid: String): ByteArray {
        val hex = uuid.replace("-", "")
        require(hex.length == 32) { "not a UUID: $uuid" }
        val be = ByteArray(16) { i -> hex.substring(i * 2, i * 2 + 2).toInt(16).toByte() }
        return byteArrayOf(
            be[3], be[2], be[1], be[0],
            be[5], be[4],
            be[7], be[6],
            be[8], be[9], be[10], be[11], be[12], be[13], be[14], be[15],
        )
    }

    private fun twoDigits(value: Int): String {
        val s = value.toString()
        return if (s.length >= 2) s else "0$s"
    }

    private fun tripletsOfBytes(bytes: ByteArray): String = buildString {
        for (b in bytes) append(threeDigits(b.toInt() and 0xFF))
    }

    private fun tripletsOfString(s: String): String = buildString {
        for (c in s) append(threeDigits(c.code))
    }

    private fun threeDigits(v: Int): String {
        val s = v.toString()
        return when (s.length) {
            1 -> "00$s"
            2 -> "0$s"
            else -> s
        }
    }

    private const val B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

    /** Standard Base64 with `=` padding (matches .NET Convert.ToBase64String). */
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
