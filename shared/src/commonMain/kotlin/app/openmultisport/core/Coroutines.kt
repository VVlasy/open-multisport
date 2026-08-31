package app.openmultisport.core

import kotlin.coroutines.cancellation.CancellationException

/**
 * [runCatching] that lets cancellation through.
 *
 * The stdlib version catches [Throwable], which includes the
 * [CancellationException] a coroutine throws when its scope is cancelled -
 * swallowing it makes a cancelled job carry on as if nothing happened. Every
 * best-effort call in a suspend function uses this instead.
 */
internal inline fun <T> runCatchingCancellable(block: () -> T): Result<T> = try {
    Result.success(block())
} catch (cancellation: CancellationException) {
    throw cancellation
} catch (failure: Throwable) {
    Result.failure(failure)
}
