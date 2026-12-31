package com.timebox.android

import android.Manifest
import android.content.Intent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.Network
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.key
import androidx.compose.runtime.saveable.LocalSaveableStateRegistry
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import androidx.lifecycle.viewmodel.compose.LocalViewModelStoreOwner
import com.timebox.android.auth.AccountAuthState
import com.timebox.android.data.AppPreferences
import com.timebox.android.data.AppSettings
import com.timebox.android.reminders.canScheduleExactAlarms
import com.timebox.android.reminders.deliverDueReminders
import com.timebox.android.ui.TimeboxApp
import com.timebox.android.ui.AccountSignInScreen
import com.timebox.android.ui.LocalAccountPlanner
import com.timebox.android.ui.LocalAccountVerified
import com.timebox.android.ui.components.DialogTone
import com.timebox.android.ui.components.SheetPrimary
import com.timebox.android.ui.components.TimeboxDialog
import com.timebox.android.ui.day.LocalSavedDayPromotion
import com.timebox.android.ui.day.SavedDayPromotion
import com.timebox.android.ui.day.SavedDayScreen
import com.timebox.android.ui.theme.TimeboxTheme
import com.timebox.android.ui.theme.TimeboxShapes
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.util.concurrent.ConcurrentHashMap

class MainActivity : ComponentActivity() {

    private var notificationsAllowed by mutableStateOf(false)
    private var exactAlarmsAllowed by mutableStateOf(true)
    private var accountForeground by mutableStateOf(false)
    private val shownReminderIds: MutableSet<String> = ConcurrentHashMap.newKeySet()
    private val notificationPermission = registerForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { notificationsAllowed = canDisplayNotifications() }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        if (BuildConfig.MULTI_USER) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) setRecentsScreenshotEnabled(false)
            else if (BuildConfig.SAVED_DAY_PREVIEW) window.addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
            showAccountPlanner()
            return
        }
        com.timebox.android.ui.day.configureRecordingStudy(intent)
        notificationsAllowed = canDisplayNotifications()
        exactAlarmsAllowed = canScheduleExactAlarms(this)

        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                while (true) {
                    kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { (application as TimeboxApplication).checkIns.tick() }
                    delay(30_000)
                }
            }
        }
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                val app = application as TimeboxApplication
                while (true) {
                    deliverDueReminders(
                        repository = app.repository,
                        notifier = app.reminderNotifier,
                        shownInProcess = shownReminderIds,
                        suppressions = app.reminderSuppressions,
                    )
                    delay(60_000)
                }
            }
        }

        setContent {
            val context = LocalContext.current
            val application = context.applicationContext as TimeboxApplication
            val repository = application.repository
            val scope = rememberCoroutineScope()

            val snackbar = remember { SnackbarHostState() }
            fun open(setting: SystemSetting) {
                if (!openSystemSetting(setting)) scope.launch { snackbar.showSnackbar(setting.unavailable) }
            }

            val systemDark = isSystemInDarkTheme()
            val stored by repository.settings.collectAsState(
                initial = AppSettings(baseUrl = "", apiKey = "", darkTheme = null)
            )
            val isDark = stored.darkTheme ?: systemDark

            SideEffect {
                WindowCompat.getInsetsController(window, window.decorView).apply {
                    isAppearanceLightStatusBars = useDarkSystemBarIcons(isDark)
                    isAppearanceLightNavigationBars = useDarkSystemBarIcons(isDark)
                }
            }

            TimeboxTheme(darkTheme = isDark) {
                TimeboxApp(
                    isDark = isDark,
                    onToggleDark = { scope.launch { repository.setDarkTheme(!isDark) } },
                    notificationsAllowed = notificationsAllowed,
                    snackbarHostState = snackbar,
                    onRequestNotificationPermission = {
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
                            !tryLaunchExternal { notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS) }
                        ) open(SystemSetting.Notifications)
                    },
                    onOpenNotificationSettings = { open(SystemSetting.Notifications) },
                    exactAlarmsAllowed = exactAlarmsAllowed,
                    onRequestExactAlarms = {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) open(SystemSetting.ExactAlarms)
                    },
                    repository = repository,
                    taskCompletion = application.taskCompletion,
                    readinessCoordinator = application.readinessCoordinator,
                )
            }
        }
        openCheckIn(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (BuildConfig.MULTI_USER) {
            receiveAccountCallback(intent)
            return
        }
        setIntent(intent)
        com.timebox.android.ui.day.configureRecordingStudy(intent)
        openCheckIn(intent)
    }

    private fun openCheckIn(intent: Intent?) {
        intent?.getStringExtra(com.timebox.android.checkin.CheckInNotifier.QUESTION)?.let { id ->
            lifecycleScope.launch { (application as TimeboxApplication).checkIns.open(id) }
            intent.removeExtra(com.timebox.android.checkin.CheckInNotifier.QUESTION)
        }
    }

    override fun onResume() {
        super.onResume()
        notificationsAllowed = canDisplayNotifications()
        if (BuildConfig.MULTI_USER) {
            accountForeground = true
            (application as TimeboxApplication).accountAuth.refreshSavedDay()
            return
        }
        exactAlarmsAllowed = canScheduleExactAlarms(this)
        (application as TimeboxApplication).plannedBlockReminders.launch { reconcile() }
    }

    override fun onPause() {
        accountForeground = false
        super.onPause()
    }

    private fun showAccountPlanner() {
        val app = application as TimeboxApplication
        val auth = app.accountAuth
        val devicePreferences = AppPreferences(app)
        auth.restore()
        receiveAccountCallback(intent)
        setIntent(Intent(Intent.ACTION_MAIN))
        setContent {
            val state by auth.state.collectAsState()
            val planner by app.accountPlanner.collectAsState()
            val saved by auth.savedDay.collectAsState()
            val settings by devicePreferences.settings.collectAsState(initial = null)
            val dark = settings?.darkTheme ?: isSystemInDarkTheme()
            val scope = rememberCoroutineScope()
            SideEffect {
                WindowCompat.getInsetsController(window, window.decorView).apply {
                    isAppearanceLightStatusBars = useDarkSystemBarIcons(dark)
                    isAppearanceLightNavigationBars = useDarkSystemBarIcons(dark)
                }
            }
            TimeboxTheme(darkTheme = dark) {
                val active = state as? AccountAuthState.Active
                val retry = state as? AccountAuthState.Retry
                val renewal = retry?.verification ?: (state as? AccountAuthState.Checking)?.verification
                val verification = if (active == null) saved?.verification ?: renewal else null
                var clockRevision by remember { mutableStateOf(0) }
                val waitingForUnlock = retry?.waitingForUnlock == true
                DisposableEffect(verification != null, waitingForUnlock, accountForeground) {
                    if (!accountForeground || (verification == null && !waitingForUnlock)) return@DisposableEffect onDispose {}
                    val changes = object : BroadcastReceiver() {
                        override fun onReceive(context: Context, intent: Intent) {
                            if (intent.action == Intent.ACTION_USER_PRESENT) auth.onUnlock()
                            clockRevision++
                        }
                    }
                    val filter = IntentFilter().apply {
                        addAction(Intent.ACTION_TIME_CHANGED)
                        addAction(Intent.ACTION_TIMEZONE_CHANGED)
                        addAction(Intent.ACTION_SCREEN_OFF)
                        addAction(Intent.ACTION_USER_PRESENT)
                    }
                    ContextCompat.registerReceiver(this@MainActivity, changes, filter, ContextCompat.RECEIVER_NOT_EXPORTED)
                    if (waitingForUnlock) auth.onUnlock()
                    onDispose { unregisterReceiver(changes) }
                }
                var eligibility by remember(verification, accountForeground, clockRevision) {
                    mutableStateOf(verification?.takeIf { accountForeground }?.let(auth::previewEligibility))
                }
                LaunchedEffect(verification, accountForeground, clockRevision) {
                    if (verification == null || !accountForeground) return@LaunchedEffect
                    while (true) {
                        val current = auth.previewEligibility(verification).also { eligibility = it } ?: break
                        auth.refreshSavedDay()
                        delay(current.recheckIn.coerceAtLeast(1))
                    }
                }
                val frame = saved?.takeIf {
                    accountForeground && auth.previewEligibility(it.verification)?.date == it.saved.day.date
                }
                val promotion = remember(saved) { saved?.let { SavedDayPromotion(it.saved.day) } }
                var automaticRetries by remember { mutableStateOf(0) }
                val canAutoRetry = accountForeground && eligibility != null && (frame != null || renewal != null)
                DisposableEffect(canAutoRetry) {
                    if (!canAutoRetry) return@DisposableEffect onDispose {}
                    val connectivity = getSystemService(ConnectivityManager::class.java)
                    var connected = connectivity.activeNetwork != null
                    val observer = object : ConnectivityManager.NetworkCallback() {
                        override fun onLost(network: Network) { connected = false }
                        override fun onAvailable(network: Network) {
                            if (!connected) lifecycleScope.launch {
                                if (accountForeground && verification?.let(auth::previewEligibility) != null) auth.retry()
                            }
                            connected = true
                        }
                    }
                    connectivity.registerDefaultNetworkCallback(observer)
                    onDispose { connectivity.unregisterNetworkCallback(observer) }
                }
                LaunchedEffect(active, retry, accountForeground, eligibility?.date, frame) {
                    if (active != null) automaticRetries = 0
                    if (retry != null && canAutoRetry) {
                        val base = (1_000L shl automaticRetries.coerceAtMost(5))
                        delay(maxOf(auth.retryAfter(retry), base + kotlin.random.Random.nextLong(base / 3)))
                        automaticRetries++
                        if (verification?.let(auth::previewEligibility) != null) auth.retry()
                    }
                }
                var confirmSignOut by remember { mutableStateOf(false) }
                val retained = state.lease != null && active == null && accountForeground && eligibility != null && renewal != null
                if (confirmSignOut && active == null && accountForeground &&
                    (frame != null || retained || retry != null || state == AccountAuthState.PendingDeletion ||
                        state == AccountAuthState.RecoveryNeedsSignIn)) {
                    TimeboxDialog(
                        title = "Discard local changes and sign out?",
                        body = "Stay signed in to let changes sync, or discard the changes saved on this device.",
                        onDismiss = { confirmSignOut = false },
                        primary = SheetPrimary.Action("Discard and sign out") {
                            confirmSignOut = false
                            auth.signOut()
                        },
                        tone = DialogTone.Destructive,
                    )
                }
                LaunchedEffect(active, accountForeground) {
                    if (active != null || !accountForeground) confirmSignOut = false
                }
                val graph = planner?.takeIf { it.lease === state.lease && (active != null || retained) }
                if (graph != null) key(graph) {
                    val registry = remember(graph) { graph.restoreUi() }
                    val startup = remember(graph) { promotion?.takeIf { frame != null } }
                    LaunchedEffect(graph, saved) {
                        saved?.let {
                            androidx.compose.runtime.withFrameNanos { }
                            auth.consumeSavedDay(it)
                        }
                    }
                    CompositionLocalProvider(
                        LocalAccountPlanner provides graph,
                        LocalAccountVerified provides (active != null),
                        LocalSavedDayPromotion provides startup,
                        LocalViewModelStoreOwner provides graph,
                        LocalSaveableStateRegistry provides registry,
                    ) {
                        TimeboxApp(
                            isDark = dark,
                            onToggleDark = { scope.launch { devicePreferences.setDarkTheme(!dark) } },
                            notificationsAllowed = notificationsAllowed,
                            onRequestNotificationPermission = {},
                            onOpenNotificationSettings = { openSystemSetting(SystemSetting.Notifications) },
                            repository = graph.repository,
                            taskCompletion = graph.taskCompletion,
                            readinessCoordinator = graph.readinessCoordinator,
                            onSignOut = auth::signOut,
                        )
                        DisposableEffect(graph) {
                            onDispose {
                                if (app.accountPlanner.value === graph) graph.saveUi(registry)
                            }
                        }
                    }
                    if (retained && !confirmSignOut) {
                        Dialog(onDismissRequest = {}, properties = DialogProperties(dismissOnBackPress = false, dismissOnClickOutside = false)) {
                            Column(Modifier.background(TimeboxTheme.colors.raised, TimeboxShapes.group).padding(22.dp)) {
                                Text("Waiting for connection", color = TimeboxTheme.colors.on, style = TimeboxTheme.type.screenTitle)
                                Row {
                                    if (retry != null) TextButton(onClick = auth::retry) { Text("Retry") }
                                    TextButton(onClick = { confirmSignOut = true }) { Text("Sign out") }
                                }
                            }
                        }
                    }
                } else if (frame != null && promotion != null) {
                    SavedDayScreen(frame.saved, promotion, onRetry = if (retry != null) auth::retry else null) {
                        confirmSignOut = true
                    }
                } else if (!accountForeground && saved != null) {
                    Box(Modifier.fillMaxSize().background(TimeboxTheme.colors.bg))
                } else {
                    AccountSignInScreen(state, auth, onSignOut = { confirmSignOut = true }) {
                        auth.beginSignIn { url ->
                            lifecycleScope.launch {
                                val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).addCategory(Intent.CATEGORY_BROWSABLE)
                                if (!tryLaunchExternal { startActivity(intent) }) auth.browserUnavailable()
                            }
                        }
                    }
                }
            }
        }
    }

    private fun receiveAccountCallback(intent: Intent?) {
        if (intent?.action == Intent.ACTION_VIEW && intent.data?.scheme != BuildConfig.APPLICATION_ID) {
            (application as TimeboxApplication).accountAuth.receiveCallback(intent.dataString)
        }
    }

    private fun canDisplayNotifications(): Boolean {
        val permissionGranted = Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) ==
            android.content.pm.PackageManager.PERMISSION_GRANTED
        return permissionGranted && NotificationManagerCompat.from(this).areNotificationsEnabled()
    }
}

internal fun useDarkSystemBarIcons(isDarkTheme: Boolean): Boolean = !isDarkTheme
