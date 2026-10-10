package app.openmultisport.core.model

import app.openmultisport.core.sync.WatchSync
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

class SnapshotCodecTest {

    private fun snapshot(credential: CheckInCredential) = CardSnapshot(
        generatedAtMillis = 1_700_000_000_000,
        member = Member("m1", "Ada", "Lovelace"),
        card = Card("c1", "Ada Lovelace", "•••• 4821", CardStatus.ACTIVE, "Plus", 1_800_000_000_000),
        credential = credential,
        usage = UsageSummary(visitsUsed = 7, visitsAllowed = 12),
        recentVisits = listOf(Visit("v1", "City Gym", "Praha", 1_699_000_000_000, "Gym", VisitStatus.ACCEPTED)),
    )

    @Test
    fun roundTripsEveryCredentialShape() {
        val credentials = listOf(
            CheckInCredential.Static(Symbology.CODE_128, "123"),
            CheckInCredential.Rotating(Symbology.QR, "MZXW6YTBOI", 60, 8, HmacAlgorithm.SHA256, "A-", "-Z"),
            CheckInCredential.Issued(Symbology.PDF_417, "payload", 1_000, 90),
            CheckInCredential.Multisport(Symbology.QR, 4821, "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", "cz", 2),
            CheckInCredential.Multisport(Symbology.QR, 4821, "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", "cz", 2).withheld(),
        )
        credentials.forEach { credential ->
            val original = snapshot(credential)
            val decoded = SnapshotCodec.decode(SnapshotCodec.encode(original))
            assertEquals(original, decoded, "round trip of ${credential::class.simpleName}")
        }
    }

    @Test
    fun decodeReturnsNullOnGarbageRatherThanThrowing() {
        assertNull(SnapshotCodec.decode("not json"))
        assertNull(SnapshotCodec.decode("{}"))
        assertNull(SnapshotCodec.decode(""))
    }

    @Test
    fun usageDerivesRemainingAndUnlimited() {
        assertEquals(5, UsageSummary(visitsUsed = 7, visitsAllowed = 12).visitsRemaining)
        assertEquals(0, UsageSummary(visitsUsed = 20, visitsAllowed = 12).visitsRemaining, "never negative")
        assertNull(UsageSummary(visitsUsed = 7).visitsRemaining)
        assertTrue(UsageSummary(visitsUsed = 7).isUnlimited)
    }

    @Test
    fun watchPayloadSurvivesTheTrip() {
        val original = snapshot(CheckInCredential.Static(Symbology.QR, "abc"))
        val payload = WatchSync.encode(original)

        assertEquals(WatchSync.PROTOCOL_VERSION, payload[WatchSync.VERSION_KEY])
        assertEquals(original, WatchSync.decode(payload))
    }

    @Test
    fun watchRejectsPayloadsItCannotUnderstand() {
        assertNull(WatchSync.decode(emptyMap()), "missing payload")
        assertNull(
            WatchSync.decode(mapOf(WatchSync.VERSION_KEY to 99, WatchSync.SNAPSHOT_KEY to "{}")),
            "a newer phone build must not be half-parsed by an old watch",
        )
        assertNull(WatchSync.decode(mapOf(WatchSync.SNAPSHOT_KEY to "garbage")))
    }
}
