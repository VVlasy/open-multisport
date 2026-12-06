package app.openmultisport.core.provider.maxfitness

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlinx.serialization.json.Json

class MaxFitnessBranchesTest {

    private fun places(json: String) = MaxFitnessBranches.places(Json.parseToJsonElement(json), providerId = "maxfitness")

    @Test
    fun readsTheListKeyedByGymId() {
        val found = places(
            """
            {
              "8": {"id": 8, "name": "Max Fitness Bory", "app_name": "Max Fitness Bory", "street": "U Borského parku 27",
                    "city": "Plzeň", "zip": "301 00", "contact_phone": "", "opening_hours": {"monday": [{"from": "06:00", "to": "23:00"}]}},
              "1": {"id": 1, "name": "Lochotín", "app_name": "Max Fitness Lochotín", "street": "Gerská 34",
                    "city": "Plzeň", "zip": "323 00", "contact_phone": "+420 603 149 695"}
            }
            """,
        )
        assertEquals(listOf("8", "1"), found.map { it.id })
        val bory = found.first()
        assertEquals("Max Fitness Bory", bory.name)
        assertEquals("U Borského parku 27, 301 00 Plzeň", bory.addressLine)
        assertNull(bory.phone)
        assertFalse(bory.hasCoordinates)
        assertEquals("maxfitness", bory.providerId)
        // The app's own name for the gym wins over the bare one.
        assertEquals("Max Fitness Lochotín", found.last().name)
        assertEquals("+420 603 149 695", found.last().phone)
    }

    @Test
    fun readsAPlainListToo() {
        val found = places("""[{"id": 5, "name": "A", "street": "S 1", "city": "C"}, {"name": "no id"}]""")
        assertEquals(listOf("5"), found.map { it.id })
        assertEquals("S 1, C", found.single().addressLine)
    }

    @Test
    fun anythingElseIsNoPlaces() {
        assertEquals(emptyList(), places("\"nothing\""))
        assertEquals(emptyList(), places("{}"))
    }
}
