package app.openmultisport.core.code

import app.openmultisport.core.model.CheckInCredential
import app.openmultisport.core.model.RenderedCode
import app.openmultisport.core.model.Symbology

/**
 * Resolves a credential against the clock.
 *
 * Deliberately pure and synchronous: the watch calls this once a second while
 * the card is on screen, with no network and no coroutines involved.
 */
object CheckInCodeEngine {

    /**
     * @param serverTime whether [nowMillis] is aligned to the server clock. It
     * only affects credentials that encode that fact (MultiSport's does); for
     * the others it is ignored.
     */
    fun render(
        credential: CheckInCredential,
        nowMillis: Long,
        serverTime: Boolean = false,
    ): RenderedCode = when (credential) {
        is CheckInCredential.None -> RenderedCode(
            payload = "",
            symbology = Symbology.TEXT,
            secondsRemaining = null,
            expiresAtMillis = null,
            isStale = true,
        )

        is CheckInCredential.Static -> RenderedCode(
            payload = credential.payload,
            symbology = credential.symbology,
            secondsRemaining = null,
            expiresAtMillis = null,
            isStale = false,
        )

        is CheckInCredential.Rotating -> {
            val epochSeconds = nowMillis / 1000
            val digits = Totp.totp(
                secret = Base32.decode(credential.secretBase32),
                epochSeconds = epochSeconds,
                periodSeconds = credential.periodSeconds,
                digits = credential.digits,
                algorithm = credential.algorithm,
            )
            val remaining = Totp.secondsRemaining(epochSeconds, credential.periodSeconds)
            RenderedCode(
                payload = credential.payloadPrefix + digits + credential.payloadSuffix,
                symbology = credential.symbology,
                secondsRemaining = remaining,
                expiresAtMillis = (epochSeconds + remaining) * 1000,
                // A derived code is never stale: the next one is always computable.
                isStale = false,
            )
        }

        is CheckInCredential.Issued -> {
            val expiresAt = credential.issuedAtMillis + credential.validForSeconds * 1000L
            val remainingMillis = expiresAt - nowMillis
            RenderedCode(
                payload = credential.payload,
                symbology = credential.symbology,
                secondsRemaining = (remainingMillis / 1000).coerceAtLeast(0).toInt(),
                expiresAtMillis = expiresAt,
                isStale = remainingMillis <= 0,
            )
        }

        is CheckInCredential.Multisport -> {
            // Regenerated every whole second from the clock; never stale, never
            // needs the network. `serverTime` only sets a flag in the payload.
            val nextSecondMillis = (nowMillis / 1000 + 1) * 1000
            RenderedCode(
                payload = VisitCode.generate(credential, nowMillis, serverTime = serverTime),
                symbology = credential.symbology,
                secondsRemaining = 1,
                expiresAtMillis = nextSecondMillis,
                isStale = false,
            )
        }

        is CheckInCredential.MaxFitness -> {
            // Built fresh each whole second from the member id and the clock
            // (with a new random IV each time). Never stale, never needs the
            // network - the watch renders it offline. `nowMillis` is already
            // server-aligned by the caller when an offset is known.
            val nextSecondMillis = (nowMillis / 1000 + 1) * 1000
            RenderedCode(
                payload = MaxFitnessQr.buildMemberQrValue(credential.memberId, nowMillis),
                symbology = credential.symbology,
                secondsRemaining = 1,
                expiresAtMillis = nextSecondMillis,
                isStale = false,
            )
        }
    }

    /**
     * Whether a fresh code has to be fetched from the provider.
     *
     * Only ever true for server-issued codes; static and derived ones are the
     * reason the watch can work on its own.
     */
    fun needsRefresh(credential: CheckInCredential, nowMillis: Long, leadSeconds: Int = 20): Boolean =
        when (credential) {
            is CheckInCredential.None,
            is CheckInCredential.Static,
            is CheckInCredential.Rotating,
            is CheckInCredential.Multisport,
            is CheckInCredential.MaxFitness,
            -> false
            is CheckInCredential.Issued -> {
                val expiresAt = credential.issuedAtMillis + credential.validForSeconds * 1000L
                nowMillis >= expiresAt - leadSeconds * 1000L
            }
        }
}
