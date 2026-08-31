package app.openmultisport.core.provider.multisport

/**
 * A minimal parser for the UTC timestamps `/UtcNow` returns, e.g.
 * `2026-08-31T19:14:27.6658404Z` (.NET's round-trip DateTime, up to 7 fractional
 * digits). Kotlin common has no date library and the project pulls in none, so
 * this does just the one shape the endpoint emits and returns epoch millis.
 */
internal object Iso8601 {

    /** Epoch millis for an ISO-8601 UTC instant, or null if it doesn't parse. */
    fun parseUtcMillis(text: String): Long? {
        val s = text.trim().trim('"')
        return runCatching {
            val year = s.substring(0, 4).toInt()
            val month = s.substring(5, 7).toInt()
            val day = s.substring(8, 10).toInt()
            val hour = s.substring(11, 13).toInt()
            val minute = s.substring(14, 16).toInt()
            val second = s.substring(17, 19).toInt()

            var fractionMillis = 0L
            val dot = s.indexOf('.', 19)
            if (dot >= 0) {
                var i = dot + 1
                val sb = StringBuilder()
                while (i < s.length && s[i].isDigit()) {
                    sb.append(s[i]); i++
                }
                // Keep the first three digits (millis); pad if shorter.
                val millisDigits = (sb.toString() + "000").substring(0, 3)
                fractionMillis = millisDigits.toLong()
            }

            val days = daysFromCivil(year, month, day)
            val seconds = days * 86_400L + hour * 3_600L + minute * 60L + second
            seconds * 1000L + fractionMillis
        }.getOrNull()
    }

    /** Days since 1970-01-01 for a proleptic-Gregorian date (Hinnant's algorithm). */
    private fun daysFromCivil(y0: Int, m: Int, d: Int): Long {
        val y = if (m <= 2) y0 - 1 else y0
        val era = (if (y >= 0) y else y - 399) / 400
        val yoe = (y - era * 400).toLong()                 // [0, 399]
        val mp = if (m > 2) m - 3 else m + 9               // [0, 11]
        val doy = (153L * mp + 2) / 5 + d - 1              // [0, 365]
        val doe = yoe * 365 + yoe / 4 - yoe / 100 + doy    // [0, 146096]
        return era.toLong() * 146_097 + doe - 719_468
    }
}
