package app.openmultisport.wear

import kotlinx.coroutines.flow.MutableStateFlow

/**
 * What the listener service tells the screen, when there is one.
 *
 * The service and the Activity share a process, so a payload applied in the
 * background reaches the screen through these flows; when there is no screen
 * the store on disk is the whole truth, and the next launch reads it. Nothing
 * here is state of its own - it only says that the store changed.
 */
object WearState {

    /** Bumped whenever the store changed because the phone said something. */
    val revision = MutableStateFlow(0)

    /** Bumped when the phone's language arrived; the Activity is rebuilt to speak it. */
    val languageRevision = MutableStateFlow(0)

    /** Bumped when the phone's look arrived; the Activity is rebuilt to wear it. */
    val themeRevision = MutableStateFlow(0)

    /** Whether the phone is connected right now. Null until first asked. */
    val phoneConnected = MutableStateFlow<Boolean?>(null)

    fun changed() {
        revision.value = revision.value + 1
    }
}
