package app.openmultisport.android.ui

import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.provider.MediaStore
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Face
import androidx.compose.material.icons.filled.HelpOutline
import androidx.compose.material.icons.filled.PhotoCamera
import androidx.compose.material.icons.filled.PhotoLibrary
import androidx.compose.material.icons.filled.SentimentDissatisfied
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import app.openmultisport.android.FaceCheck
import app.openmultisport.android.Photos
import app.openmultisport.android.R
import kotlinx.coroutines.launch
import java.io.File

/**
 * Picking a face photo: the system camera, or the photo picker.
 *
 * The camera first: the photo this asks for is the holder's face, and the
 * usual answer to "we need your face" is to take one now. The system camera
 * app takes the picture into a temporary file, so no camera permission is
 * asked for, and the app never sees the camera itself.
 */
class PhotoPicker(
    val cameraAvailable: Boolean,
    val takePhoto: () -> Unit,
    val chooseFromLibrary: () -> Unit,
)

@Composable
fun rememberPhotoPicker(onPicked: (Bitmap) -> Unit, onError: (String) -> Unit): PhotoPicker {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val picked by rememberUpdatedState(onPicked)
    val failed by rememberUpdatedState(onError)
    val couldNotLoad = stringResource(R.string.photo_could_not_load)

    val captureUri = remember {
        val directory = File(context.cacheDir, "captures").apply { mkdirs() }
        FileProvider.getUriForFile(context, "${context.packageName}.files", File(directory, "capture.jpg"))
    }

    fun load(uri: Uri) {
        scope.launch {
            val bitmap = Photos.load(context, uri)
            if (bitmap != null) picked(bitmap) else failed(couldNotLoad)
        }
    }

    val camera = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { taken ->
        if (taken) load(captureUri)
    }
    val library = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) load(uri)
    }
    val cameraAvailable = remember {
        context.packageManager.resolveActivity(Intent(MediaStore.ACTION_IMAGE_CAPTURE), 0) != null
    }

    return remember {
        PhotoPicker(
            cameraAvailable = cameraAvailable,
            takePhoto = { camera.launch(captureUri) },
            chooseFromLibrary = {
                library.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
            },
        )
    }
}

/** Runs the face check on a photo the moment it is picked, and says what it found. */
@Composable
fun rememberFaceCheck(photo: Bitmap?): FaceCheck.Result? {
    var result by remember(photo) { mutableStateOf<FaceCheck.Result?>(null) }
    LaunchedEffect(photo) {
        result = null
        if (photo != null) result = FaceCheck.check(photo)
    }
    return result
}

@Composable
fun FaceCheckLabel(result: FaceCheck.Result?) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        when (result) {
            FaceCheck.Result.FOUND -> {
                Icon(Icons.Default.Face, contentDescription = null, tint = Tone.green, modifier = Modifier.size(16.dp))
                Text(stringResource(R.string.face_detected), style = MaterialTheme.typography.bodySmall, color = Tone.green)
            }
            FaceCheck.Result.NOT_FOUND -> {
                Icon(Icons.Default.SentimentDissatisfied, contentDescription = null, tint = Tone.orange, modifier = Modifier.size(16.dp))
                Text(stringResource(R.string.face_not_found), style = MaterialTheme.typography.bodySmall, color = Tone.orange)
            }
            FaceCheck.Result.UNAVAILABLE -> {
                // Said plainly rather than dressed up as a verdict: the check
                // did not run, so nothing has been decided about the photo.
                Icon(Icons.Default.HelpOutline, contentDescription = null, tint = Tone.secondary, modifier = Modifier.size(16.dp))
                Text(stringResource(R.string.face_unavailable), style = MaterialTheme.typography.bodySmall, color = Tone.secondary)
            }
            null -> {
                CircularProgressIndicator(modifier = Modifier.size(14.dp), strokeWidth = 2.dp)
                Text(stringResource(R.string.face_checking), style = MaterialTheme.typography.bodySmall, color = Tone.secondary)
            }
        }
    }
}

/** The camera and library buttons, side by side, labels short enough not to wrap. */
@Composable
fun PhotoSourceButtons(picker: PhotoPicker, hasPhoto: Boolean) {
    Row(horizontalArrangement = Arrangement.spacedBy(9.dp), modifier = Modifier.fillMaxWidth()) {
        if (picker.cameraAvailable) {
            OutlinedButton(onClick = picker.takePhoto, modifier = Modifier.weight(1f)) {
                Icon(Icons.Default.PhotoCamera, contentDescription = null, modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(6.dp))
                Text(stringResource(if (hasPhoto) R.string.photo_retake else R.string.photo_take))
            }
        }
        OutlinedButton(onClick = picker.chooseFromLibrary, modifier = Modifier.weight(1f)) {
            Icon(Icons.Default.PhotoLibrary, contentDescription = null, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(6.dp))
            Text(stringResource(R.string.photo_library))
        }
    }
}

/**
 * Pick a face photo, preview it, and say whether a face was found in it.
 * Shared by the Change photo screen and the photo step of card setup, so the
 * two cannot drift on what counts as an acceptable picture.
 */
@Composable
fun PhotoCaptureBlock(photo: Bitmap?, faceResult: FaceCheck.Result?, picker: PhotoPicker) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.fillMaxWidth()) {
        PhotoSourceButtons(picker, hasPhoto = photo != null)
        if (photo != null) {
            Image(
                photo.asImageBitmap(),
                contentDescription = null,
                contentScale = ContentScale.Fit,
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = 300.dp)
                    .clip(RoundedCornerShape(12.dp)),
            )
            FaceCheckLabel(faceResult)
        }
    }
}
