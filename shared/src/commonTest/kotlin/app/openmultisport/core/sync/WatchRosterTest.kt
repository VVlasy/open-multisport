package app.openmultisport.core.sync

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class WatchRosterTest {

    private val day = 24L * 60 * 60 * 1000

    @Test
    fun recordsNewWatchesAndRefreshesKnownOnes() {
        var roster = WatchRoster.record(emptyList(), "A", "Work watch", 1_000)
        roster = WatchRoster.record(roster, "B", "Gym watch", 2_000)
        roster = WatchRoster.record(roster, "a", null, 3_000)

        val current = WatchRoster.current(roster, 3_000)
        assertEquals(listOf("A", "B"), current.map { it.id }, "one entry per watch, ids matched case-insensitively")
        assertEquals("Work watch", current[0].name, "a nameless request keeps the known name")
        assertEquals(3_000, current[0].lastSeenMillis)
    }

    @Test
    fun aNewNameReplacesTheOldOne() {
        var roster = WatchRoster.record(emptyList(), "A", "Old", 1_000)
        roster = WatchRoster.record(roster, "A", "  Renamed  ", 2_000)
        assertEquals("Renamed", roster.single().name)
    }

    @Test
    fun forgetsWatchesSilentForTooLong() {
        val now = 100 * day
        var roster = WatchRoster.record(emptyList(), "old", null, now - WatchRoster.FORGET_AFTER_MILLIS - 1)
        roster = WatchRoster.record(roster, "recent", null, now - day)
        assertEquals(listOf("recent"), WatchRoster.current(roster, now).map { it.id })
    }

    @Test
    fun roundTripsAndToleratesGarbage() {
        val roster = WatchRoster.record(emptyList(), "A", "Watch", 1_000)
        assertEquals(roster, WatchRoster.decode(WatchRoster.encode(roster)))
        assertTrue(WatchRoster.decode("not json").isEmpty())
        assertTrue(WatchRoster.decode(null).isEmpty())
    }
}
