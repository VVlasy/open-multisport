package app.openmultisport.core.code

/**
 * A compact, pure-Kotlin AES block cipher with CBC + PKCS#7, encrypt only.
 *
 * It exists for the same reason [Totp], [Hmac] and [Base32] do: so a check-in
 * code can be produced in common code, on the watch, with no platform crypto
 * and no coroutines. The one caller is [MaxFitnessQr], whose token is an
 * AES-256-CBC blob; we only ever encrypt, so the inverse cipher is omitted.
 *
 * Correctness is pinned by `AesTest` against the FIPS-197 AES-256 known-answer
 * and an OpenSSL-generated CBC vector - treat those tests as the spec.
 */
internal object Aes {

    private val SBOX: IntArray = intArrayOf(
        0x63, 0x7c, 0x77, 0x7b, 0xf2, 0x6b, 0x6f, 0xc5, 0x30, 0x01, 0x67, 0x2b, 0xfe, 0xd7, 0xab, 0x76,
        0xca, 0x82, 0xc9, 0x7d, 0xfa, 0x59, 0x47, 0xf0, 0xad, 0xd4, 0xa2, 0xaf, 0x9c, 0xa4, 0x72, 0xc0,
        0xb7, 0xfd, 0x93, 0x26, 0x36, 0x3f, 0xf7, 0xcc, 0x34, 0xa5, 0xe5, 0xf1, 0x71, 0xd8, 0x31, 0x15,
        0x04, 0xc7, 0x23, 0xc3, 0x18, 0x96, 0x05, 0x9a, 0x07, 0x12, 0x80, 0xe2, 0xeb, 0x27, 0xb2, 0x75,
        0x09, 0x83, 0x2c, 0x1a, 0x1b, 0x6e, 0x5a, 0xa0, 0x52, 0x3b, 0xd6, 0xb3, 0x29, 0xe3, 0x2f, 0x84,
        0x53, 0xd1, 0x00, 0xed, 0x20, 0xfc, 0xb1, 0x5b, 0x6a, 0xcb, 0xbe, 0x39, 0x4a, 0x4c, 0x58, 0xcf,
        0xd0, 0xef, 0xaa, 0xfb, 0x43, 0x4d, 0x33, 0x85, 0x45, 0xf9, 0x02, 0x7f, 0x50, 0x3c, 0x9f, 0xa8,
        0x51, 0xa3, 0x40, 0x8f, 0x92, 0x9d, 0x38, 0xf5, 0xbc, 0xb6, 0xda, 0x21, 0x10, 0xff, 0xf3, 0xd2,
        0xcd, 0x0c, 0x13, 0xec, 0x5f, 0x97, 0x44, 0x17, 0xc4, 0xa7, 0x7e, 0x3d, 0x64, 0x5d, 0x19, 0x73,
        0x60, 0x81, 0x4f, 0xdc, 0x22, 0x2a, 0x90, 0x88, 0x46, 0xee, 0xb8, 0x14, 0xde, 0x5e, 0x0b, 0xdb,
        0xe0, 0x32, 0x3a, 0x0a, 0x49, 0x06, 0x24, 0x5c, 0xc2, 0xd3, 0xac, 0x62, 0x91, 0x95, 0xe4, 0x79,
        0xe7, 0xc8, 0x37, 0x6d, 0x8d, 0xd5, 0x4e, 0xa9, 0x6c, 0x56, 0xf4, 0xea, 0x65, 0x7a, 0xae, 0x08,
        0xba, 0x78, 0x25, 0x2e, 0x1c, 0xa6, 0xb4, 0xc6, 0xe8, 0xdd, 0x74, 0x1f, 0x4b, 0xbd, 0x8b, 0x8a,
        0x70, 0x3e, 0xb5, 0x66, 0x48, 0x03, 0xf6, 0x0e, 0x61, 0x35, 0x57, 0xb9, 0x86, 0xc1, 0x1d, 0x9e,
        0xe1, 0xf8, 0x98, 0x11, 0x69, 0xd9, 0x8e, 0x94, 0x9b, 0x1e, 0x87, 0xe9, 0xce, 0x55, 0x28, 0xdf,
        0x8c, 0xa1, 0x89, 0x0d, 0xbf, 0xe6, 0x42, 0x68, 0x41, 0x99, 0x2d, 0x0f, 0xb0, 0x54, 0xbb, 0x16,
    )

    private val RCON: IntArray = intArrayOf(
        0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1b, 0x36, 0x6c, 0xd8, 0xab, 0x4d,
    )

    /** Multiply by 2 in GF(2^8). */
    private fun xtime(b: Int): Int {
        val shifted = b shl 1
        return (if (b and 0x80 != 0) shifted xor 0x11b else shifted) and 0xff
    }

    /** GF(2^8) multiply. */
    private fun mul(a: Int, b: Int): Int {
        var x = a
        var y = b
        var product = 0
        while (y != 0) {
            if (y and 1 != 0) product = product xor x
            x = xtime(x)
            y = y shr 1
        }
        return product and 0xff
    }

    /**
     * Expands [key] (16/24/32 bytes → AES-128/192/256) into (Nr+1) 16-byte
     * round keys, flattened column-major.
     */
    private fun expandKey(key: ByteArray): Array<IntArray> {
        val nk = key.size / 4
        val nr = nk + 6
        val totalWords = 4 * (nr + 1)
        val words = Array(totalWords) { IntArray(4) }
        for (i in 0 until nk) {
            words[i] = intArrayOf(
                key[4 * i].toInt() and 0xff,
                key[4 * i + 1].toInt() and 0xff,
                key[4 * i + 2].toInt() and 0xff,
                key[4 * i + 3].toInt() and 0xff,
            )
        }
        for (i in nk until totalWords) {
            var temp = words[i - 1].copyOf()
            if (i % nk == 0) {
                temp = intArrayOf(temp[1], temp[2], temp[3], temp[0]) // RotWord
                for (j in 0 until 4) temp[j] = SBOX[temp[j]]           // SubWord
                temp[0] = temp[0] xor RCON[i / nk - 1]
            } else if (nk > 6 && i % nk == 4) {
                for (j in 0 until 4) temp[j] = SBOX[temp[j]]
            }
            val prev = words[i - nk]
            words[i] = IntArray(4) { (prev[it] xor temp[it]) and 0xff }
        }
        return Array(nr + 1) { round ->
            val rk = IntArray(16)
            for (c in 0 until 4) {
                val w = words[round * 4 + c]
                for (r in 0 until 4) rk[c * 4 + r] = w[r]
            }
            rk
        }
    }

    private fun addRoundKey(state: IntArray, rk: IntArray) {
        for (i in 0 until 16) state[i] = state[i] xor rk[i]
    }

    private fun subBytes(state: IntArray) {
        for (i in 0 until 16) state[i] = SBOX[state[i]]
    }

    /** Rows shifted left by their index; state is column-major (r + 4*c). */
    private fun shiftRows(state: IntArray) {
        val out = IntArray(16)
        for (r in 0 until 4) {
            for (c in 0 until 4) {
                out[r + 4 * c] = state[r + 4 * ((c + r) % 4)]
            }
        }
        out.copyInto(state)
    }

    private fun mixColumns(state: IntArray) {
        for (c in 0 until 4) {
            val base = 4 * c
            val a0 = state[base]
            val a1 = state[base + 1]
            val a2 = state[base + 2]
            val a3 = state[base + 3]
            state[base] = mul(a0, 2) xor mul(a1, 3) xor a2 xor a3
            state[base + 1] = a0 xor mul(a1, 2) xor mul(a2, 3) xor a3
            state[base + 2] = a0 xor a1 xor mul(a2, 2) xor mul(a3, 3)
            state[base + 3] = mul(a0, 3) xor a1 xor a2 xor mul(a3, 2)
        }
    }

    private fun encryptBlock(input: ByteArray, roundKeys: Array<IntArray>): ByteArray {
        val nr = roundKeys.size - 1
        val state = IntArray(16) { input[it].toInt() and 0xff }
        addRoundKey(state, roundKeys[0])
        for (round in 1 until nr) {
            subBytes(state)
            shiftRows(state)
            mixColumns(state)
            addRoundKey(state, roundKeys[round])
        }
        subBytes(state)
        shiftRows(state)
        addRoundKey(state, roundKeys[nr])
        return ByteArray(16) { state[it].toByte() }
    }

    /**
     * AES-CBC encryption with PKCS#7 padding.
     *
     * [key] must be 16/24/32 bytes; [iv] 16 bytes. Output is the ciphertext
     * only - the IV is the caller's to prepend if the format wants it. A
     * block-aligned input gains a full extra block of padding, exactly as
     * CryptoJS's Pkcs7 does.
     */
    fun cbcEncryptPkcs7(data: ByteArray, key: ByteArray, iv: ByteArray): ByteArray {
        require(iv.size == 16) { "IV must be 16 bytes" }
        require(key.size == 16 || key.size == 24 || key.size == 32) { "key must be 16/24/32 bytes" }
        val roundKeys = expandKey(key)
        val padLen = 16 - (data.size % 16)
        val padded = ByteArray(data.size + padLen)
        data.copyInto(padded)
        for (i in data.size until padded.size) padded[i] = padLen.toByte()

        val out = ByteArray(padded.size)
        var prev = iv
        var offset = 0
        while (offset < padded.size) {
            val block = ByteArray(16) { (padded[offset + it].toInt() xor prev[it].toInt()).toByte() }
            val enc = encryptBlock(block, roundKeys)
            enc.copyInto(out, offset)
            prev = enc
            offset += 16
        }
        return out
    }
}
