package app.openmultisport.android.ui

import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.IconButton
import app.openmultisport.android.cards.CardType
import app.openmultisport.android.cards.CardTypeBadge
import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.ContextWrapper
import android.graphics.Bitmap
import android.text.format.DateUtils
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import app.openmultisport.android.CachedRemoteImage
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Build
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Error
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.openmultisport.android.R
import app.openmultisport.core.model.RenderedCode
import app.openmultisport.core.render.BarcodeRenderer
import java.text.DateFormat
import java.util.Date
import java.util.Locale

// ── Formatting ─────────────────────────────────────────────────────────

@Composable
fun currentLocale(): Locale {
    // Read off the configuration rather than `Locale.getDefault()`, so a
    // language switch (which recreates the Activity) is observed here too.
    val locales = LocalConfiguration.current.locales
    return if (locales.isEmpty) Locale.ENGLISH else locales[0]
}

@Composable
fun formatDate(millis: Long): String =
    DateFormat.getDateInstance(DateFormat.MEDIUM, currentLocale()).format(Date(millis))

@Composable
fun formatTime(millis: Long): String =
    DateFormat.getTimeInstance(DateFormat.SHORT, currentLocale()).format(Date(millis))

@Composable
fun formatDateTime(millis: Long): String =
    DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT, currentLocale()).format(Date(millis))

/** "3 minutes ago", "yesterday" - the platform's own relative wording. */
fun formatRelative(millis: Long): String =
    DateUtils.getRelativeTimeSpanString(millis, System.currentTimeMillis(), DateUtils.MINUTE_IN_MILLIS).toString()

fun Context.findActivity(): Activity? {
    var current: Context = this
    while (current is ContextWrapper) {
        if (current is Activity) return current
        current = current.baseContext
    }
    return null
}

// ── The mark ───────────────────────────────────────────────────────────

/**
 * In the content rather than the app bar: the bar can only render a title
 * small and centred, and this is a masthead - large, left, and happy to
 * scroll away.
 */
@Composable
fun Masthead(title: String? = null, artUrl: String? = null, type: CardType? = null, onSettings: (() -> Unit)? = null) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        // A provider's card wears the provider's masthead: its card art and
        // its name. The app's own mark stands in until the art has downloaded.
        if (type != null) {
            CardTypeBadge(type, 34.dp)
        } else if (artUrl != null) {
            CachedRemoteImage(
                artUrl,
                contentDescription = null,
                modifier = Modifier.width(53.dp).height(34.dp).clip(RoundedCornerShape(6.dp)),
                contentScale = ContentScale.Crop,
            ) { AppMark(size = 34.dp) }
        } else {
            AppMark(size = 34.dp)
        }
        Text(
            title ?: stringResource(R.string.app_title),
            style = MaterialTheme.typography.headlineMedium,
            fontWeight = FontWeight.Bold,
            modifier = Modifier.weight(1f),
        )
        // The card's own page of Settings.
        if (onSettings != null) {
            IconButton(onClick = onSettings) {
                Icon(Icons.Default.Settings, contentDescription = stringResource(R.string.card_settings))
            }
        }
    }
}

@Composable
fun AppMark(size: Dp) {
    Image(
        painter = painterResource(R.drawable.app_mark),
        contentDescription = null,
        modifier = Modifier.size(size).clip(RoundedCornerShape(size / 4)),
    )
}

// ── Status tokens ──────────────────────────────────────────────────────

/** A compact state token, for things that are a *state* rather than a value. */
@Composable
fun StatusPill(text: String, color: Color, icon: ImageVector? = null) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        modifier = Modifier
            .clip(CircleShape)
            .background(color.copy(alpha = 0.18f))
            .padding(horizontal = 8.dp, vertical = 3.dp),
    ) {
        if (icon != null) Icon(icon, contentDescription = null, tint = color, modifier = Modifier.size(12.dp))
        Text(text, style = MaterialTheme.typography.labelSmall, color = color)
    }
}

/**
 * The graphical lead a Settings section opens with: one symbol, one sentence,
 * one semantic colour, on a tinted ground. Deliberately one row tall.
 */
@Composable
fun SectionStatusPanel(
    tint: Color,
    title: String,
    caption: String? = null,
    captionIcon: ImageVector? = null,
    busy: Boolean = false,
    icon: @Composable () -> Unit,
) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp),
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(tint.copy(alpha = 0.12f))
            .padding(12.dp),
    ) {
        Box(Modifier.width(34.dp), contentAlignment = Alignment.Center) { icon() }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(title, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold, color = tint)
            if (caption != null) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    if (captionIcon != null) {
                        Icon(captionIcon, contentDescription = null, tint = Tone.secondary, modifier = Modifier.size(12.dp))
                    }
                    Text(caption, style = MaterialTheme.typography.bodySmall, color = Tone.secondary)
                }
            }
        }
        if (busy) CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
    }
}

/** The mark on a row that only exists because developer settings are on. */
@Composable
fun DeveloperBadge() {
    Icon(
        Icons.Default.Build,
        contentDescription = stringResource(R.string.developer_only),
        tint = Tone.purple,
        modifier = Modifier.size(14.dp),
    )
}

/**
 * A long opaque identifier, on its own full-width line under a small label.
 * Copy is a long press rather than a button, so the row stays inert on purpose.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun IdentityRow(label: String, value: String, monospaced: Boolean = true, developerOnly: Boolean = false) {
    val context = LocalContext.current
    Column(
        verticalArrangement = Arrangement.spacedBy(3.dp),
        modifier = Modifier
            .fillMaxWidth()
            .combinedClickable(
                onClick = {},
                onLongClick = {
                    val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                    clipboard.setPrimaryClip(ClipData.newPlainText(label, value))
                },
            )
            .padding(vertical = 4.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
            Text(label, style = MaterialTheme.typography.bodySmall, color = Tone.secondary)
            if (developerOnly) DeveloperBadge()
        }
        Text(
            value,
            style = if (monospaced) MaterialTheme.typography.labelSmall.copy(fontFamily = FontFamily.Monospace)
            else MaterialTheme.typography.bodySmall,
            color = if (monospaced) MaterialTheme.colorScheme.onSurface else Tone.secondary,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/** A label on the left, a value on the right - the settings row shape. */
@Composable
fun LabeledValue(label: String, value: @Composable () -> Unit) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth().padding(vertical = 8.dp),
    ) {
        Text(label, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
        value()
    }
}

// ── Grouped sections ───────────────────────────────────────────────────

/** A titled group of rows on a card, with an optional explanation under it. */
@Composable
fun SettingsSection(
    title: String? = null,
    footer: String? = null,
    footerColor: Color = Tone.secondary,
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(Modifier.fillMaxWidth()) {
        if (title != null) {
            Text(
                title.uppercase(),
                style = MaterialTheme.typography.labelSmall,
                color = Tone.secondary,
                modifier = Modifier.padding(start = 16.dp, bottom = 6.dp),
            )
        }
        Surface(
            shape = RoundedCornerShape(14.dp),
            color = MaterialTheme.colorScheme.surfaceContainer,
            modifier = Modifier.fillMaxWidth(),
        ) {
            Column(Modifier.padding(horizontal = 16.dp, vertical = 6.dp), content = content)
        }
        if (footer != null) {
            Text(
                footer,
                style = MaterialTheme.typography.bodySmall,
                color = footerColor,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
            )
        }
    }
}

@Composable
fun RowDivider() {
    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
}

// ── Setup building blocks ──────────────────────────────────────────────

/**
 * The card, at the top of every setup screen, completing as the flow goes. It
 * is the progress indicator: grey with an empty photo ring before anything is
 * known, then the holder's name once the account has answered, then their
 * face and a green chip once the card is here.
 */
@Composable
fun SetupCardHero(
    name: String?,
    subtitle: String?,
    photo: Bitmap?,
    chip: String,
    chipTint: Color,
    isSealed: Boolean = false,
) {
    val green = Tone.green
    Row(
        horizontalArrangement = Arrangement.spacedBy(13.dp),
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(MaterialTheme.colorScheme.surfaceContainer)
            .then(if (isSealed) Modifier.border(1.dp, green.copy(alpha = 0.3f), RoundedCornerShape(14.dp)) else Modifier)
            .padding(14.dp),
    ) {
        Box(contentAlignment = Alignment.BottomEnd) {
            val ringTint = when {
                photo != null -> Color.Transparent
                name == null -> MaterialTheme.colorScheme.outlineVariant
                else -> MaterialTheme.colorScheme.primary.copy(alpha = 0.45f)
            }
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .size(62.dp)
                    .clip(RoundedCornerShape(16.dp))
                    .background(
                        if (name == null) MaterialTheme.colorScheme.surfaceContainerHighest
                        else MaterialTheme.colorScheme.primary.copy(alpha = 0.09f),
                    )
                    .border(1.5.dp, ringTint, RoundedCornerShape(16.dp)),
            ) {
                if (photo != null) {
                    Image(photo.asImageBitmap(), contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.size(62.dp))
                } else {
                    Icon(
                        Icons.Default.Person,
                        contentDescription = null,
                        tint = if (name == null) Tone.secondary else MaterialTheme.colorScheme.primary.copy(alpha = 0.4f),
                        modifier = Modifier.size(28.dp),
                    )
                }
            }
            if (isSealed) {
                Icon(
                    Icons.Default.CheckCircle,
                    contentDescription = null,
                    tint = green,
                    modifier = Modifier.size(22.dp).background(MaterialTheme.colorScheme.surfaceContainer, CircleShape),
                )
            }
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            if (name != null) {
                Text(name, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (subtitle != null) Text(subtitle, style = MaterialTheme.typography.bodySmall, color = Tone.secondary)
            } else {
                // Two bars where the name and plan will go, so the card is
                // recognisably the same object before and after.
                Box(Modifier.width(150.dp).height(11.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainerHighest))
                Box(Modifier.width(96.dp).height(9.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surfaceContainerHighest))
            }
            Spacer(Modifier.height(3.dp))
            StatusPill(chip, chipTint)
        }
    }
}

/**
 * One step of the setup checklist. Three states, and only one of them is
 * tall: a step you have not reached is a title, a step you have finished
 * collapses to a tick and its answer, and the live one opens in place.
 */
sealed interface SetupStepState {
    data class Done(val answer: String?) : SetupStepState
    data object Active : SetupStepState
    data object Waiting : SetupStepState
    data object Failed : SetupStepState
}

@Composable
fun SetupStep(
    title: String,
    detail: String? = null,
    state: SetupStepState,
    content: @Composable ColumnScope.() -> Unit = {},
) {
    Column(
        Modifier
            .fillMaxWidth()
            .background(if (state == SetupStepState.Active) MaterialTheme.colorScheme.surface.copy(alpha = 0.5f) else Color.Transparent)
            .alpha(if (state == SetupStepState.Waiting) 0.4f else 1f),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 14.dp),
        ) {
            StepMarker(state)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    title,
                    style = MaterialTheme.typography.bodyLarge,
                    fontWeight = if (state == SetupStepState.Active) FontWeight.SemiBold else FontWeight.Normal,
                )
                if (detail != null) Text(detail, style = MaterialTheme.typography.bodySmall, color = Tone.secondary)
            }
            if (state is SetupStepState.Done && state.answer != null) {
                Text(state.answer, style = MaterialTheme.typography.bodyMedium, color = Tone.secondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        if (state == SetupStepState.Active) {
            Column(
                Modifier.padding(start = 50.dp, end = 16.dp, bottom = 16.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
                content = content,
            )
        }
    }
}

@Composable
private fun StepMarker(state: SetupStepState) {
    when (state) {
        is SetupStepState.Done -> Icon(Icons.Default.CheckCircle, contentDescription = null, tint = Tone.green, modifier = Modifier.size(22.dp))
        SetupStepState.Active -> Box(Modifier.size(22.dp).border(2.dp, MaterialTheme.colorScheme.primary, CircleShape))
        SetupStepState.Waiting -> Box(Modifier.size(22.dp).border(1.5.dp, MaterialTheme.colorScheme.outlineVariant, CircleShape))
        SetupStepState.Failed -> Icon(Icons.Default.Error, contentDescription = null, tint = Tone.red, modifier = Modifier.size(22.dp))
    }
}

/** The steps, as one grouped card with hairlines between them. */
@Composable
fun SetupStepList(content: @Composable ColumnScope.() -> Unit) {
    Column(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(MaterialTheme.colorScheme.surfaceContainer),
        content = content,
    )
}

@Composable
fun SetupStepDivider() {
    HorizontalDivider(modifier = Modifier.padding(start = 50.dp), color = MaterialTheme.colorScheme.outlineVariant)
}

/**
 * The one thing on the screen that is worth stopping for. Amber says "this
 * costs you something"; anything merely worth knowing takes the accent colour.
 */
@Composable
fun SetupCallout(
    lead: String,
    body: String,
    icon: ImageVector = Icons.Default.Warning,
    tint: Color = Tone.orange,
) {
    Row(
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.Top,
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(tint.copy(alpha = 0.11f))
            .padding(13.dp),
    ) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(16.dp).padding(top = 1.dp))
        Text(
            buildString { append(lead); append(' '); append(body) },
            style = MaterialTheme.typography.bodySmall,
            color = tint.copy(alpha = 0.95f),
        )
    }
}

/** The single filled button, pinned to the bottom of every setup screen. */
@Composable
fun SetupPrimaryButton(title: String, busy: Boolean = false, disabled: Boolean = false, onClick: () -> Unit) {
    val enabled = !disabled && !busy
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 50.dp)
            .clip(CircleShape)
            .background(if (disabled) MaterialTheme.colorScheme.surfaceContainerHighest else MaterialTheme.colorScheme.primary)
            .combinedClickable(enabled = enabled, onClick = onClick),
    ) {
        if (busy) {
            CircularProgressIndicator(modifier = Modifier.size(22.dp), strokeWidth = 2.dp, color = Color.White)
        } else {
            Text(
                title,
                style = MaterialTheme.typography.titleMedium,
                color = if (disabled) Tone.secondary else Color.White,
            )
        }
    }
}

// ── The code ───────────────────────────────────────────────────────────

/**
 * Draws the code, or the payload as text when no generator is available.
 * ZXing, shared with the watch app, so both draw from the same code path.
 */
@Composable
fun CheckInCode(code: RenderedCode, maxHeight: Dp = 260.dp, modifier: Modifier = Modifier) {
    val linear = BarcodeRenderer.isLinear(code.symbology)
    // Not re-encoded on every recomposition: MultiSport's payload is re-derived
    // every few seconds and the rest of the screen redraws for other reasons.
    val bitmap = remember(code.payload, code.symbology) {
        BarcodeRenderer.bitmap(code, if (linear) 800 else 600, if (linear) 320 else 600)
    }
    Box(modifier.alpha(if (code.isStale) 0.35f else 1f), contentAlignment = Alignment.Center) {
        if (bitmap != null) {
            Image(
                bitmap = bitmap.asImageBitmap(),
                contentDescription = stringResource(R.string.code_description),
                filterQuality = FilterQuality.None,
                modifier = Modifier
                    .fillMaxWidth(if (linear) 0.95f else 0.72f)
                    .heightIn(max = maxHeight)
                    .clip(RoundedCornerShape(8.dp))
                    .background(Color.White)
                    .padding(8.dp),
            )
        } else {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    code.payload,
                    fontFamily = FontFamily.Monospace,
                    style = MaterialTheme.typography.titleLarge,
                    textAlign = TextAlign.Center,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    stringResource(R.string.code_cannot_draw, code.symbology.name),
                    style = MaterialTheme.typography.labelSmall,
                    color = Tone.secondary,
                )
            }
        }
    }
}

/** A hairline caption under an icon, the way the platform lays out an empty state. */
@Composable
fun EmptyState(icon: ImageVector, title: String, description: String? = null, action: (@Composable () -> Unit)? = null) {
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier.fillMaxWidth().padding(24.dp),
    ) {
        Icon(icon, contentDescription = null, tint = Tone.secondary, modifier = Modifier.size(44.dp))
        Text(title, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
        if (description != null) {
            Text(description, style = MaterialTheme.typography.bodyMedium, color = Tone.secondary, textAlign = TextAlign.Center)
        }
        action?.invoke()
    }
}

/** A tiny type ramp helper: the 11sp caption the card uses. */
val captionSize = 11.sp
