package app.openmultisport.android

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import java.io.File

/**
 * The face shown on the card. Local-only, because `SubmitPhotoChange` carries
 * no image bytes - this file is the only copy there is.
 *
 * Keyed on the provider but *stamped* with the account it belongs to, and a
 * load for a different account gets nothing rather than one member's face on
 * another member's card. Same shape as the iOS `AvatarStore`.
 *
 * It used to go further and delete the file on such a load, as the official
 * app's `GetUserPhoto` does. That was safe with one account in the app; with
 * several side by side, anything that asked for one account's face while
 * another was the live one destroyed the only copy there is. A read must not
 * delete: the file goes when the account signs out, or when a new face is
 * saved over it.
 */
object AvatarStore {

    fun save(context: Context, image: Bitmap, providerId: String, account: String?) {
        file(context, providerId).outputStream().use {
            image.compress(Bitmap.CompressFormat.JPEG, 85, it)
        }
        val owner = ownerFile(context, providerId)
        if (account != null) owner.writeText(account) else owner.delete()
    }

    /**
     * @param account the member the face must belong to. A face stamped with
     * anyone else is not returned; null means "not known yet" and gets
     * whatever is stored. Never deletes - see above.
     */
    fun load(context: Context, providerId: String, account: String? = null): Bitmap? {
        val file = file(context, providerId)
        if (!file.exists()) return null
        if (account != null) {
            val owner = ownerFile(context, providerId)
            if (owner.exists() && owner.readText() != account) return null
        }
        return BitmapFactory.decodeFile(file.absolutePath)
    }

    fun exists(context: Context, providerId: String, account: String? = null): Boolean =
        load(context, providerId, account) != null

    fun delete(context: Context, providerId: String) {
        file(context, providerId).delete()
        ownerFile(context, providerId).delete()
    }

    private fun file(context: Context, providerId: String) =
        File(context.filesDir, "avatar_$providerId.jpg")

    private fun ownerFile(context: Context, providerId: String) =
        File(context.filesDir, "avatar_$providerId.owner")
}
