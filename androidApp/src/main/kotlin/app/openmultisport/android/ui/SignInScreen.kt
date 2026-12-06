package app.openmultisport.android.ui

import app.openmultisport.android.ProviderChoice
import app.openmultisport.android.cards.CardTypeBadge
import app.openmultisport.android.cards.CardTypes
import android.content.Intent
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.filled.Error
import androidx.compose.material.icons.filled.OpenInNew
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.text.style.TextAlign
import androidx.core.net.toUri
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openmultisport.android.CardViewModel
import app.openmultisport.android.CoreEnvironment
import app.openmultisport.android.R
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SignInScreen(viewModel: CardViewModel, onOpenSettings: () -> Unit, onCancel: (() -> Unit)? = null) {
    val context = LocalContext.current
    val facts by viewModel.facts.collectAsStateWithLifecycle()
    // The provider this sign-in is for, by name: the person has to know which
    // account the form wants, and the line under it says this app is not that
    // provider's.
    val providerName = facts.providerChoice.displayName
    val scope = rememberCoroutineScope()
    var identifier by rememberSaveable { mutableStateOf("") }
    var secret by rememberSaveable { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    var isWorking by remember { mutableStateOf(false) }
    val passwordFocus = remember { FocusRequester() }

    // Only where the address for this region is known: a sign-up link that
    // opens another country's portal is worse than no link at all.
    val signUpUrl = CoreEnvironment.currentRegion(context)?.signUpUrl?.takeIf {
        it.isNotEmpty() && CoreEnvironment.providerChoice(context) == ProviderChoice.MULTISPORT
    }

    fun submit() {
        // The keyboard's Go key reaches this too, and it does not know the
        // button is disabled. Empty fields are answered here rather than by
        // the server, which replies with `invalid_request` and a link to
        // OpenIddict's documentation.
        if (identifier.isEmpty() || secret.isEmpty()) {
            error = "Enter your email and password."
            return
        }
        error = null
        isWorking = true
        scope.launch {
            error = viewModel.signIn(identifier.trim(), secret)
            isWorking = false
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        AppMark(size = 22.dp)
                        Text(stringResource(R.string.app_title), style = MaterialTheme.typography.titleMedium)
                    }
                },
                navigationIcon = {
                    if (onCancel != null) TextButton(onClick = onCancel) { Text(stringResource(R.string.common_cancel)) }
                },
                actions = {
                    IconButton(onClick = onOpenSettings) {
                        Icon(Icons.Default.Settings, contentDescription = stringResource(R.string.tab_settings))
                    }
                },
            )
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .imePadding()
                .padding(horizontal = 20.dp, vertical = 12.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Spacer(Modifier.height(12.dp))
            // The card being added, by its own mark: this is adding a Max
            // Fitness card, or a MultiSport one, not signing in to the app.
            val cardType = CardTypes.account(CoreEnvironment.providerChoice(context))
            CardTypeBadge(cardType, 76.dp)
            Text(stringResource(R.string.settings_add_type_card, cardType.name()), style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
            Text(
                stringResource(R.string.signin_subtitle, providerName),
                style = MaterialTheme.typography.bodyMedium,
                color = Tone.secondary,
                textAlign = TextAlign.Center,
            )
            Spacer(Modifier.height(12.dp))

            // The username and password content types are what make Android
            // treat this as a login form, so a password manager can fill it.
            OutlinedTextField(
                value = identifier,
                onValueChange = { identifier = it },
                label = { Text(stringResource(R.string.signin_email)) },
                singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email, imeAction = ImeAction.Next),
                keyboardActions = KeyboardActions(onNext = { passwordFocus.requestFocus() }),
                modifier = Modifier.fillMaxWidth(),
            )
            OutlinedTextField(
                value = secret,
                onValueChange = { secret = it },
                label = { Text(stringResource(R.string.signin_password)) },
                singleLine = true,
                visualTransformation = PasswordVisualTransformation(),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Go),
                keyboardActions = KeyboardActions(onGo = { submit() }),
                modifier = Modifier.fillMaxWidth().focusRequester(passwordFocus),
            )

            if (signUpUrl != null) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { context.startActivity(Intent(Intent.ACTION_VIEW, signUpUrl.toUri())) },
                    horizontalArrangement = Arrangement.End,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(stringResource(R.string.signin_no_account), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.primary)
                    Spacer(Modifier.size(3.dp))
                    Icon(Icons.Default.OpenInNew, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(12.dp))
                }
            }

            error?.let { message ->
                // Server bodies can run to five hundred characters of JSON.
                // Whatever arrives here is set as a short sentence with an
                // icon, in a row the layout can absorb.
                Row(
                    verticalAlignment = Alignment.Top,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(Tone.red.copy(alpha = 0.09f))
                        .padding(12.dp),
                ) {
                    Icon(Icons.Default.Error, contentDescription = null, tint = Tone.red, modifier = Modifier.size(18.dp))
                    Text(localizedSignInError(message), color = Tone.red, style = MaterialTheme.typography.bodyMedium, maxLines = 4)
                }
            }

            Button(
                onClick = ::submit,
                enabled = !isWorking && identifier.isNotEmpty() && secret.isNotEmpty(),
                modifier = Modifier.fillMaxWidth().height(50.dp),
            ) {
                if (isWorking) {
                    CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.dp, color = MaterialTheme.colorScheme.onPrimary)
                } else {
                    Icon(Icons.AutoMirrored.Filled.ArrowForward, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.size(6.dp))
                    Text(stringResource(R.string.signin_action), style = MaterialTheme.typography.titleMedium)
                }
            }

            Text(
                stringResource(R.string.signin_keystore_note),
                style = MaterialTheme.typography.bodySmall,
                color = Tone.secondary,
            )
            Text(
                stringResource(R.string.signin_disclaimer, stringResource(R.string.app_title), providerName),
                style = MaterialTheme.typography.bodySmall,
                color = Tone.secondary,
            )
        }
    }
}

/**
 * The provider's sign-in sentences are composed in Kotlin, where the app's
 * language switch cannot reach - and they are a fixed, known set. The known
 * ones are re-said here in the app's language; anything novel passes through
 * verbatim, because a verbatim oddity beats a confident sentence about
 * something never seen.
 */
@Composable
fun localizedSignInError(message: String): String = when (message) {
    "That email or password wasn't accepted." -> stringResource(R.string.signin_error_rejected)
    "Enter your email and password." -> stringResource(R.string.signin_error_empty)
    "Too many attempts. Wait a moment and try again." -> stringResource(R.string.signin_error_rate_limited)
    "The provider's server had a problem. Try again shortly." -> stringResource(R.string.signin_error_server)
    else -> message
}
