package app.openmultisport.core.model

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class PlaceMatchTest {

    private fun ref(key: String, group: String, name: String?, lat: Double = 50.1266, lon: Double = 14.4401) =
        PlaceRef(key, group, name, lat, lon)

    @Test
    fun namesAreComparedWithoutCaseMarksOrPunctuation() {
        assertEquals("maxfitnesskrakov", PlaceMatch.nameKey("MAX FITNESS – Krakov"))
        assertEquals("plaveckystadionpodoli", PlaceMatch.nameKey("Plavecký stadion Podolí"))
        assertEquals("", PlaceMatch.nameKey(null))
    }

    @Test
    fun aGymListedByTwoCardsIsOnePlace() {
        val chain = ref("mf/7", "MAXFITNESS", "Max Fitness Krakov")
        // The network's pin is across the road and its name spelt its own way.
        val network = ref("ms/1200", "MULTISPORT", "MAX Fitness Krakov", lat = 50.1271, lon = 14.4409)
        assertTrue(PlaceMatch.same(chain, network))
    }

    @Test
    fun aNeighbourAtTheSameAddressStaysItsOwnPlace() {
        val gym = ref("mf/7", "MAXFITNESS", "Max Fitness Krakov")
        val sauna = ref("ms/1201", "MULTISPORT", "Saunia - Centrum Krakov")
        assertFalse(PlaceMatch.same(gym, sauna))
    }

    @Test
    fun theSameNameFarAwayIsAnotherPlace() {
        val here = ref("mf/7", "MAXFITNESS", "Max Fitness")
        val there = ref("ms/9", "MULTISPORT", "Max Fitness", lat = 50.0755, lon = 14.4378)
        assertFalse(PlaceMatch.same(here, there))
    }

    @Test
    fun oneCardsOwnPlacesAreNeverMerged() {
        assertFalse(PlaceMatch.same(ref("ms/1", "MULTISPORT", "Hala A"), ref("ms/2", "MULTISPORT", "Hala A")))
    }

    @Test
    fun aLongerNameThatHoldsTheOtherIsTheSamePlace() {
        assertTrue(PlaceMatch.same(ref("a", "A", "Max Fitness Krakov"), ref("b", "B", "Max Fitness Krakov Praha 8")))
        // Too short to say anything.
        assertFalse(PlaceMatch.same(ref("a", "A", "Fitness"), ref("b", "B", "Fitness Krakov")))
    }

    @Test
    fun mergeNamesEachSharedPlaceOnce() {
        val refs = listOf(
            ref("ms/1200", "MULTISPORT", "Max Fitness Krakov"),
            ref("ms/1201", "MULTISPORT", "Saunia - Centrum Krakov"),
            ref("mf/7", "MAXFITNESS", "Max Fitness Krakov"),
            ref("ms/3", "MULTISPORT", null, lat = 49.19, lon = 16.61),
        )
        assertEquals(listOf(listOf("ms/1200", "mf/7")), PlaceMatch.merge(refs))
    }

    @Test
    fun namesAreAskedForOnlyBesideAnotherCardsPlace() {
        val refs = listOf(
            ref("ms/1200", "MULTISPORT", null),
            ref("ms/1201", "MULTISPORT", "Saunia - Centrum Krakov"),
            ref("mf/7", "MAXFITNESS", "Max Fitness Krakov"),
            ref("ms/3", "MULTISPORT", null, lat = 49.19, lon = 16.61),
        )
        assertEquals(listOf("ms/1200"), PlaceMatch.unnamedNear(refs, limit = 10))
    }
}
