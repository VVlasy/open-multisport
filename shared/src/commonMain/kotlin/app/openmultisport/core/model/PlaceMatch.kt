package app.openmultisport.core.model

import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.sqrt

/**
 * A place as [PlaceMatch] needs it: who lists it, what they call it, where.
 *
 * @property key unique among the places compared, and what the answers name.
 * @property group the card type that lists it; one place is never merged
 *   with another of its own group.
 */
data class PlaceRef(
    val key: String,
    val group: String,
    val name: String?,
    val latitude: Double,
    val longitude: Double,
)

/**
 * Tells when two card types list the same place - a gym that is a chain's
 * own and a partner of a network too - so a map shows it once, under both.
 *
 * Two listings are one place when they are a short walk apart and carry the
 * same name. The address alone is not enough: a sauna and a gym in one
 * building share it. Positions differ between services, and one looked up
 * from a street address can sit across the road, so "a short walk" is
 * generous and the name does the telling.
 */
object PlaceMatch {

    /** How far apart two listings of one place can be, in metres. */
    const val REACH_METRES: Double = 300.0

    /**
     * A name as it is compared: letters and digits only, lower case, without
     * diacritics. "MAX FITNESS – Krakov" and "Max Fitness Krakov" are one.
     */
    fun nameKey(name: String?): String {
        if (name == null) return ""
        val out = StringBuilder(name.length)
        for (raw in name.lowercase()) {
            val c = PLAIN[raw] ?: raw
            if (c.isLetterOrDigit()) out.append(c)
        }
        return out.toString()
    }

    /** Whether two listings, of different groups, are one place. */
    fun same(a: PlaceRef, b: PlaceRef): Boolean {
        if (a.group == b.group) return false
        if (metres(a, b) > REACH_METRES) return false
        val x = nameKey(a.name)
        val y = nameKey(b.name)
        if (x.isEmpty() || y.isEmpty()) return false
        if (x == y) return true
        // One service adds a word - "Max Fitness Krakov" and "Max Fitness
        // Krakov Praha 8" - but a short name inside a long one says little.
        val (short, long) = if (x.length <= y.length) x to y else y to x
        return short.length >= MIN_CONTAINED && long.contains(short)
    }

    /**
     * The listings that are one place, as lists of their keys: each of two
     * or more, no two of one group, in the order given. A listing that is
     * nobody else's is in none.
     */
    fun merge(refs: List<PlaceRef>): List<List<String>> {
        val grid = Grid(refs)
        val taken = HashSet<String>()
        val merged = ArrayList<List<String>>()
        for (ref in refs) {
            if (ref.key in taken) continue
            var set: MutableList<PlaceRef>? = null
            for (other in grid.near(ref)) {
                if (other.key in taken || other.key == ref.key) continue
                if (set?.any { it.group == other.group } == true) continue
                if (!same(ref, other)) continue
                set = (set ?: mutableListOf(ref)).also { it.add(other) }
            }
            if (set != null) {
                set.forEach { taken.add(it.key) }
                merged.add(set.map { it.key })
            }
        }
        return merged
    }

    /**
     * The listings without a name that sit within reach of another group's:
     * the ones whose names have to be asked for before [merge] can tell.
     * Those beside a listing that has its name come first; at most [limit].
     */
    fun unnamedNear(refs: List<PlaceRef>, limit: Int): List<String> {
        val grid = Grid(refs)
        val besideNamed = ArrayList<String>()
        val besideUnnamed = ArrayList<String>()
        for (ref in refs) {
            if (!ref.name.isNullOrBlank()) continue
            val others = grid.near(ref).filter { it.group != ref.group && metres(ref, it) <= REACH_METRES }
            when {
                others.any { !it.name.isNullOrBlank() } -> besideNamed.add(ref.key)
                others.isNotEmpty() -> besideUnnamed.add(ref.key)
            }
        }
        return (besideNamed + besideUnnamed).take(limit)
    }

    /** Close enough for a few hundred metres: a flat map of the neighbourhood. */
    fun metres(a: PlaceRef, b: PlaceRef): Double {
        val north = (a.latitude - b.latitude) * METRES_PER_DEGREE
        val east = (a.longitude - b.longitude) * METRES_PER_DEGREE * cos((a.latitude + b.latitude) / 2 * PI / 180)
        return sqrt(north * north + east * east)
    }

    /** Places by map square, so each is compared with its neighbours alone. */
    private class Grid(refs: List<PlaceRef>) {
        private val cells = HashMap<Long, MutableList<PlaceRef>>()

        init {
            for (ref in refs) cells.getOrPut(cell(row(ref), column(ref))) { mutableListOf() }.add(ref)
        }

        fun near(ref: PlaceRef): List<PlaceRef> {
            val row = row(ref)
            val column = column(ref)
            val found = ArrayList<PlaceRef>()
            for (r in row - 1..row + 1) for (c in column - 1..column + 1) cells[cell(r, c)]?.let(found::addAll)
            return found
        }

        // Squares no smaller than the reach: about 330 m north to south, and
        // as much east to west up to the latitude of Helsinki.
        private fun row(ref: PlaceRef) = floor(ref.latitude / 0.003).toLong()
        private fun column(ref: PlaceRef) = floor(ref.longitude / 0.006).toLong()
        private fun cell(row: Long, column: Long) = row * 1_000_000L + column
    }

    private const val METRES_PER_DEGREE = 111_320.0
    private const val MIN_CONTAINED = 8

    /** Letters with their marks off, for the languages the app speaks. */
    private val PLAIN: Map<Char, Char> = buildMap {
        fun plain(letters: String, to: Char) = letters.forEach { put(it, to) }
        plain("áàâäãå", 'a')
        plain("čćç", 'c')
        plain("ďđ", 'd')
        plain("éěèêë", 'e')
        plain("ğ", 'g')
        plain("íìîïı", 'i')
        plain("ľĺł", 'l')
        plain("ňńñ", 'n')
        plain("óòôöõő", 'o')
        plain("řŕ", 'r')
        plain("šśş", 's')
        plain("ťţ", 't')
        plain("úůùûüű", 'u')
        plain("ýÿ", 'y')
        plain("žźż", 'z')
    }
}
