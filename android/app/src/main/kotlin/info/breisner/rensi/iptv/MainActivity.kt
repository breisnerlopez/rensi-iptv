package info.breisner.rensi.iptv

import android.app.Activity
import android.app.PictureInPictureParams
import android.content.ComponentName
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.speech.RecognizerIntent
import android.telephony.PhoneStateListener
import android.telephony.TelephonyCallback
import android.telephony.TelephonyManager
import android.util.Rational
import android.view.KeyEvent
import com.ryanheise.audioservice.AudioServiceActivity
import info.breisner.rensi.iptv.videoplane.VideoPlaneHost
import io.flutter.embedding.android.TransparencyMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private val pipChannel = "info.breisner.rensi.iptv/pip"
    private val pipEventsChannel = "info.breisner.rensi.iptv/pip_events"
    private val voiceChannel = "info.breisner.rensi.iptv/voice"
    private val hwVolumeChannel = "info.breisner.rensi.iptv/hwvolume"
    private val callStateChannel = "info.breisner.rensi.iptv/callstate"
    private val tvHomeChannel = "info.breisner.rensi.iptv/tvhome"

    // TV home screen (preview channels + Watch Next). Its blocking work runs on
    // [TvHomeThreads], which outlive this activity as the engine does.
    private var tvHomeMethodChannel: MethodChannel? = null
    // A rensi://open?… link that launched the activity and Dart has not seen
    // yet. Dart collects it with "takeInitialLink" at start and on every
    // resume (the engine is cached and outlives the activity, so a relaunch
    // lands in an isolate that is already running); it is handed out once.
    private var pendingTvLink: String? = null
    // Set when the system is re-creating the activity: its intent is then the
    // one that originally launched it, not a new selection of a card.
    internal var restoredFromState = false
        private set
    // "Add this row to the home screen?" is a system dialog started for result;
    // same single-pending-Result discipline as the voice overlay below.
    private val tvBrowsableRequestCode = 0x5442 // 'TB'
    private var pendingTvBrowsableResult: MethodChannel.Result? = null
    private var pendingTvBrowsableKey: String? = null
    private var tvHomePublisher: TvHomePublisher? = null

    // While casting, the phone's hardware VOLUME_UP/DOWN keys must control the
    // TV's cast volume, not the phone's. Dart flips [castingActive] via the
    // hwvolume channel; [dispatchKeyEvent] consumes the keys and forwards each
    // press to Dart only while it is true. When false, the keys fall through to
    // the system unchanged (normal phone volume).
    private var hwVolumeMethodChannel: MethodChannel? = null
    private var castingActive = false

    // The system voice overlay is a foreign activity: we hand its result back
    // to Dart through a saved MethodChannel.Result, completed exactly once in
    // onActivityResult, or by a search intent (see [searchEndsDictation]). Only
    // one at a time, so a second launch can't orphan the first Result.
    private val voiceRequestCode = 0x5645 // 'VE'
    private var tookOverDictation = false

    // Dictation inside the search screen, with no overlay.
    private var voiceListener: VoiceListener? = null

    // Searches coming from the Assistant / Google TV global search.
    private val assistantSearch = AssistantSearch()

    // Playlists and videos opened from another app ("Open with Rensi").
    private val openWith = OpenWith()

    private var pipEventSink: EventChannel.EventSink? = null
    // Last aspect ratio requested by Dart, used by auto-PiP on user-leave.
    private var lastAspectRatio: Rational = Rational(16, 9)
    // Whether Dart wants us to enter PiP automatically on home/back gesture.
    private var autoPipEnabled: Boolean = false

    // Phone call-state bridge (feature: pause the cast on an incoming call). Dart
    // listens on [callStateChannel] ONLY while casting AND the toggle is on; on
    // onListen we register a telephony listener that emits "ringing"/"offhook"/
    // "idle", and on onCancel we UNREGISTER it (so we never hold the listener —
    // nor need READ_PHONE_STATE — when the feature is inactive). Registration is
    // wrapped in try/catch: without the permission it can throw SecurityException
    // or simply deliver nothing; either way we no-op and never crash.
    private var callStateSink: EventChannel.EventSink? = null
    // API < 31 path (legacy PhoneStateListener via TelephonyManager.listen).
    private var phoneStateListener: PhoneStateListener? = null
    // API >= 31 path (TelephonyCallback via registerTelephonyCallback). Kept as
    // Any? so the class still loads on older API levels (the type is 31+).
    private var telephonyCallback: Any? = null

    // Raw remote keys for "Probar mando" and the remapping screen (observes only).
    private var remoteKeys: info.breisner.rensi.iptv.input.RemoteKeyChannel? = null

    // Before the engine exists: creating it already runs Dart (see TvDevice).
    override fun provideFlutterEngine(context: android.content.Context): FlutterEngine? {
        TvDevice.publish(context)
        DrawEngine.prepare(context)
        return super.provideFlutterEngine(context)
    }

    // Plano de vídeo de la TV: en automático solo en MediaTek. Se decide una
    // vez, porque la transparencia queda fijada al crear la vista de Flutter.
    private val usesVideoPlane by lazy { VideoPlaneHost.activoPara(this, isTelevision()) }
    private var videoPlane: VideoPlaneHost? = null
    private var cine: info.breisner.rensi.iptv.cine.CineChannel? = null

    override fun getTransparencyMode(): TransparencyMode =
        if (usesVideoPlane) TransparencyMode.transparent else super.getTransparencyMode()

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        videoPlane?.cierra()
        videoPlane = null
        cine?.cierra()
        cine = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        if (usesVideoPlane) {
            videoPlane = VideoPlaneHost(this).also {
                it.conecta(flutterEngine.dartExecutor.binaryMessenger)
            }
        }
        cine = info.breisner.rensi.iptv.cine.CineChannel(
            this, flutterEngine.dartExecutor.binaryMessenger,
        )
        // Diagnostics and self-update channel (no-op if the cached engine has it).
        flutterEngine.plugins.add(info.breisner.rensi.iptv.update.RensiSystemPlugin())
        // rensi://grupo?c=… de la página de invitación (no-op si ya está).
        flutterEngine.plugins.add(GroupInviteLinkPlugin())
        // Cast receiver: reachable from the background (no-op if already added).
        flutterEngine.plugins.add(info.breisner.rensi.iptv.cast.CastReceiverPlugin())
        // Grabar con otra app delante: servicio que mantiene vivo el proceso.
        flutterEngine.plugins.add(info.breisner.rensi.iptv.recording.RecordingPlugin())
        // Touch player: window brightness, media volume and floating-window buttons.
        flutterEngine.plugins.add(info.breisner.rensi.iptv.player.TouchPlayerPlugin())
        remoteKeys = info.breisner.rensi.iptv.input.RemoteKeyChannel(
            flutterEngine.dartExecutor.binaryMessenger,
        )
        TvDevice.push(this, flutterEngine.dartExecutor.binaryMessenger)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, pipChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAvailable" -> result.success(isPipSupported())
                    "isTelevision" -> result.success(isTelevision())
                    // La TV en reposo (POWER): detrás no queda nadie mirando.
                    "isScreenOff" -> result.success(
                        getSystemService(android.os.PowerManager::class.java)
                            ?.isInteractive == false
                    )
                    "deviceInfo" -> VideoDeviceInfo.read(isTelevision()) { info ->
                        runOnUiThread { result.success(info) }
                    }
                    // Último recurso si el decodificador se queda bloqueado: solo
                    // terminar el proceso lo libera.
                    "restartApp" -> {
                        val again = Intent.makeRestartActivityTask(componentName)
                        // Con un enlace rensi://open, la app vuelve a ese título.
                        (call.arguments as? String)?.let {
                            again.action = Intent.ACTION_VIEW
                            again.data = android.net.Uri.parse(it)
                        }
                        startActivity(again)
                        Runtime.getRuntime().exit(0)
                    }
                    "refreshSurface" -> DrawEngine.refreshSurface(this) { result.success(it) }
                    "videoImages" -> try {
                        result.success(
                            VideoImages.inspect(
                                flutterEngine.renderer, call.arguments == true))
                    } catch (e: Exception) {
                        result.error("videoImages", e.toString(), null)
                    }
                    "setAutoEnter" -> {
                        autoPipEnabled = (call.arguments as? Boolean) ?: false
                        result.success(null)
                    }
                    "updateAspectRatio" -> {
                        val w = (call.argument<Int>("width") ?: 16).coerceAtLeast(1)
                        val h = (call.argument<Int>("height") ?: 9).coerceAtLeast(1)
                        lastAspectRatio = clampAspect(Rational(w, h))
                        result.success(null)
                    }
                    "enterPip" -> {
                        val w = (call.argument<Int>("width") ?: lastAspectRatio.numerator)
                            .coerceAtLeast(1)
                        val h = (call.argument<Int>("height") ?: lastAspectRatio.denominator)
                            .coerceAtLeast(1)
                        result.success(enterPip(clampAspect(Rational(w, h))))
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, pipEventsChannel)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    pipEventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    pipEventSink = null
                }
            })

        val voice = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, voiceChannel)
        val listener = VoiceListener(this, voice)
        voiceListener = listener
        voice.setMethodCallHandler { call, result ->
                if (!listener.handle(call, result)) when (call.method) {
                    "isVoiceAvailable" -> result.success(isVoiceAvailable())
                    "startVoiceSearch" -> startVoiceSearch(
                        call.argument<String>("locale"),
                        call.argument<String>("prompt"),
                        result,
                    )
                    "cancelVoiceSearch" -> {
                        cancelVoiceSearch()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        hwVolumeMethodChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, hwVolumeChannel).apply {
                setMethodCallHandler { call, result ->
                    when (call.method) {
                        "setCastingActive" -> {
                            castingActive = (call.arguments as? Boolean) ?: false
                            result.success(null)
                        }
                        "ping" -> result.success(null)
                        else -> result.notImplemented()
                    }
                }
            }

        val tvKeeper = TvHomeKeeper(applicationContext)
        val tvHome = tvKeeper.publisher
        TvHomeThreads.provider.execute { TvHomeJobService.appOpened(applicationContext) }
        tvHomePublisher = tvHome
        tvHomeMethodChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, tvHomeChannel).apply {
                setMethodCallHandler { call, result ->
                    when (call.method) {
                        "takeInitialLink" -> {
                            val link = pendingTvLink
                            pendingTvLink = null
                            result.success(link)
                        }
                        "isSupported" -> result.success(
                            try {
                                tvHome.isSupported()
                            } catch (_: Throwable) {
                                false
                            },
                        )
                        "syncChannel", "removeChannel", "clearChannel", "syncWatchNext",
                        "withdraw", "playlistOpened", "status", "launcher" ->
                            runTvHome(call.method, result) {
                                when (call.method) {
                                    "syncChannel" -> tvKeeper.syncChannel(
                                        call.argument<String>("key") ?: "",
                                        call.argument<String>("name") ?: "",
                                        call.argument<String>("appLink") ?: "rensi://open",
                                        call.argument<List<Map<String, Any?>>>("programs")
                                            ?: emptyList(),
                                        call.argument<List<String>>("replaces") ?: emptyList(),
                                    )
                                    "removeChannel" ->
                                        tvKeeper.removeChannel(call.argument<String>("key") ?: "")
                                    "clearChannel" ->
                                        tvKeeper.clearChannel(
                                            call.argument<String>("key") ?: "",
                                            call.argument<List<String>>("replaces")
                                                ?: emptyList(),
                                        )
                                    "launcher" -> tvHome.launcherPackage()
                                    "syncWatchNext" -> tvKeeper.syncWatchNext(
                                        call.argument<List<Map<String, Any?>>>("items")
                                            ?: emptyList(),
                                        call.argument<Boolean>("purge") ?: false,
                                    )
                                    "playlistOpened" ->
                                        tvKeeper.playlistOpened(call.argument<String>("playlist") ?: "")
                                    "withdraw" -> tvKeeper.withdraw(
                                        TvHomeWithdrawal(
                                            categories = call.argument<List<String>>("categories")
                                                .orEmpty().toSet(),
                                            playlist = call.argument<String>("playlist"),
                                            allResume = call.argument<Boolean>("allResume")
                                                ?: false,
                                            resumeKeys = call.argument<List<String>>("resume")
                                                .orEmpty().toSet(),
                                            everything = call.argument<Boolean>("everything")
                                                ?: false,
                                            channels = call.argument<String>("channelsOf")
                                                ?.let { of ->
                                                    mapOf(
                                                        of to call.argument<List<String>>("channels")
                                                            .orEmpty().toSet(),
                                                    )
                                                }.orEmpty(),
                                        ),
                                    )
                                    else -> tvHome.status()
                                }
                            }
                        "prepareCards" ->
                            runTvHome(call.method, result, TvHomeThreads.posters) {
                                TvCardRenderer(applicationContext).prepare(
                                    call.argument<List<Map<String, Any?>>>("cards")
                                        ?: emptyList(),
                                    call.argument<Boolean>("wide") ?: false,
                                    call.argument<Number>("timeoutMs")?.toLong() ?: 5_000L,
                                )
                            }
                        "requestBrowsable" ->
                            requestTvRowBrowsable(tvHome, call.argument<String>("key") ?: "", result)
                        else -> result.notImplemented()
                    }
                }
            }
        tvHomeMethodChannel?.let(TvHomeJobService::askWhileAlive)
        // Launched by a home-screen card. Not when the system re-creates the
        // activity or reopens it from Recents: both replay the old intent and
        // would open the same title a second time.
        val replayed = restoredFromState ||
            ((intent?.flags ?: 0) and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0
        if (!replayed) tvLinkOf(intent)?.let { pendingTvLink = it }
        // With the voice overlay on top, its search intent opens this instance.
        val searched = !replayed && !searchEndsDictation(intent)
        assistantSearch.attach(flutterEngine, if (searched) intent else null)
        VisibleFiles.attach(applicationContext, flutterEngine)
        openWith.attach(applicationContext, flutterEngine, if (replayed) null else intent)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, callStateChannel)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    callStateSink = events
                    registerCallStateListener()
                }

                override fun onCancel(arguments: Any?) {
                    unregisterCallStateListener()
                    callStateSink = null
                }
            })
    }

    // Only our own rensi://open links are forwarded; any other VIEW data is ignored.
    private fun tvLinkOf(intent: Intent?): String? {
        val data = intent?.data ?: return null
        if (intent.action != Intent.ACTION_VIEW) return null
        if (data.scheme != "rensi" || data.host != "open") return null
        return data.toString()
    }

    // Warm start: the app is already running when a home-screen card is opened.
    // Pushed to Dart, or parked for "takeInitialLink" if nobody is listening
    // yet — one or the other, so a link is never delivered twice.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (!searchEndsDictation(intent)) assistantSearch.onNewIntent(intent)
        openWith.onNewIntent(applicationContext, intent)
        val link = tvLinkOf(intent) ?: return
        val channel = tvHomeMethodChannel
        if (channel == null) {
            pendingTvLink = link
            return
        }
        channel.invokeMethod("onLink", link, object : MethodChannel.Result {
            override fun success(result: Any?) {}
            override fun error(code: String, message: String?, details: Any?) {}
            override fun notImplemented() {
                pendingTvLink = link
            }
        })
    }

    // Runs blocking TV-provider work on the tvhome thread and answers [result]
    // on the main thread, whatever happens. Throwable, not Exception: an Error
    // from a vendor's provider must still complete the Dart future (which is
    // what the sync queue waits on), and a launcher row never crashes the app.
    // Only the class name is reported: messages can carry URIs.
    private fun runTvHome(
        operation: String,
        result: MethodChannel.Result,
        executor: java.util.concurrent.Executor = TvHomeThreads.provider,
        work: () -> Any?,
    ) {
        try {
            executor.execute {
                try {
                    val value = work()
                    runOnUiThread { result.success(value) }
                } catch (t: Throwable) {
                    TvHomePublisher.recordError(operation, t)
                    runOnUiThread { result.error("tvhome", t.javaClass.simpleName, null) }
                }
            }
        } catch (t: Throwable) {
            // Not even a thread to be had.
            result.error("tvhome", t.javaClass.simpleName, null)
        }
    }

    // Asks the user, through the system dialog, to add the row [key] to the
    // home screen. Answers true when the row ends up shown. The provider is
    // read off the main thread; the dialog is started from it.
    private fun requestTvRowBrowsable(
        tvHome: TvHomePublisher,
        key: String,
        result: MethodChannel.Result,
    ) {
        try {
            TvHomeThreads.provider.execute {
                var shown = false
                var request: Intent? = null
                try {
                    shown = tvHome.isChannelBrowsable(key)
                    if (!shown) request = tvHome.browsableRequestIntent(key)
                } catch (_: Throwable) {
                }
                runOnUiThread {
                    val ask = request
                    if (shown || ask == null || pendingTvBrowsableResult != null ||
                        isFinishing || isDestroyed
                    ) {
                        result.success(shown)
                    } else {
                        pendingTvBrowsableResult = result
                        pendingTvBrowsableKey = key
                        try {
                            startActivityForResult(ask, tvBrowsableRequestCode)
                        } catch (_: Throwable) {
                            // No launcher component handles the request.
                            pendingTvBrowsableResult = null
                            pendingTvBrowsableKey = null
                            result.success(false)
                        }
                    }
                }
            }
        } catch (_: Throwable) {
            result.success(false)
        }
    }

    // The dialog closed. RESULT_OK means the user accepted; the provider is
    // asked as well because it is what the settings screen will show next.
    private fun onTvBrowsableResult(resultCode: Int) {
        val pending = pendingTvBrowsableResult ?: return
        val key = pendingTvBrowsableKey
        val tvHome = tvHomePublisher
        pendingTvBrowsableResult = null
        pendingTvBrowsableKey = null
        val accepted = resultCode == Activity.RESULT_OK
        if (key == null || tvHome == null) {
            pending.success(accepted)
            return
        }
        try {
            TvHomeThreads.provider.execute {
                val shown = try {
                    tvHome.isChannelBrowsable(key)
                } catch (_: Throwable) {
                    accepted
                }
                runOnUiThread { pending.success(shown || accepted) }
            }
        } catch (_: Throwable) {
            pending.success(accepted)
        }
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        // Read before super.onCreate: that is what calls configureFlutterEngine.
        restoredFromState = savedInstanceState != null
        val restoredTookOver =
            savedInstanceState?.getBoolean(OverlayDictation.STATE_TOOK_OVER) == true
        super.onCreate(savedInstanceState)
        // Only for the instance that took over a dictation, or its re-creation
        // by the system: Dart said it to the one below and won't repeat it, and
        // Android 16 would close the app on BACK.
        if (OverlayDictation.repeatsBack(tookOverDictation, restoredTookOver, dartHandlesBack)) {
            tookOverDictation = true
            setFrameworkHandlesBack(true)
        }
    }

    override fun onSaveInstanceState(outState: android.os.Bundle) {
        super.onSaveInstanceState(outState)
        if (tookOverDictation) outState.putBoolean(OverlayDictation.STATE_TOOK_OVER, true)
    }

    // Just remembers what Dart last said.
    override fun setFrameworkHandlesBack(frameworkHandlesBack: Boolean) {
        dartHandlesBack = frameworkHandlesBack
        super.setFrameworkHandlesBack(frameworkHandlesBack)
    }

    override fun onStop() {
        voiceListener?.onStop()
        super.onStop()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        voiceListener?.onPermissionsResult(requestCode, grantResults)
    }

    override fun onDestroy() {
        voiceListener?.onDestroy()
        // Same for a dictation in flight: its answer, if any, goes to the next
        // instance (see onVoiceResult).
        overlayDictation.take(this)?.let {
            try {
                it.error("destroyed", null, null)
            } catch (_: Throwable) {
            }
        }
        // The dialog can't report back to a destroyed activity: don't leave
        // Dart waiting.
        pendingTvBrowsableResult?.let {
            pendingTvBrowsableResult = null
            pendingTvBrowsableKey = null
            try {
                it.success(false)
            } catch (_: Throwable) {
            }
        }
        // The channel handler is left alone: Dart goes on publishing through it,
        // and a new instance may already have registered its own on the shared
        // engine.
        super.onDestroy()
    }

    // Maps an Android CALL_STATE_* constant to the string Dart expects and pushes
    // it to the sink (on the main thread — EventSink is not thread-safe).
    private fun emitCallState(state: Int) {
        val name = when (state) {
            TelephonyManager.CALL_STATE_RINGING -> "ringing"
            TelephonyManager.CALL_STATE_OFFHOOK -> "offhook"
            else -> "idle"
        }
        runOnUiThread { callStateSink?.success(name) }
    }

    // Registers the phone-state listener behind the API-level split. Best-effort:
    // if READ_PHONE_STATE isn't granted the platform can throw SecurityException
    // (or just never deliver) — we catch and no-op so the feature degrades to
    // "never pauses" instead of crashing.
    private fun registerCallStateListener() {
        val tm = getSystemService(TELEPHONY_SERVICE) as? TelephonyManager ?: return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val cb = object : TelephonyCallback(), TelephonyCallback.CallStateListener {
                    override fun onCallStateChanged(state: Int) = emitCallState(state)
                }
                telephonyCallback = cb
                tm.registerTelephonyCallback(mainExecutor, cb)
            } else {
                val listener = object : PhoneStateListener() {
                    @Deprecated("Deprecated in API 31; used only on API < 31")
                    override fun onCallStateChanged(state: Int, phoneNumber: String?) =
                        emitCallState(state)
                }
                phoneStateListener = listener
                @Suppress("DEPRECATION")
                tm.listen(listener, PhoneStateListener.LISTEN_CALL_STATE)
            }
        } catch (_: SecurityException) {
            // No READ_PHONE_STATE → silently give up (feature just won't pause).
        } catch (_: Exception) {
            // Any other platform hiccup → no-op, never crash the activity.
        }
    }

    // Releases the listener so we don't hold it (nor the permission requirement)
    // once Dart stops listening (cast ended / toggle off). Idempotent.
    private fun unregisterCallStateListener() {
        val tm = getSystemService(TELEPHONY_SERVICE) as? TelephonyManager
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                (telephonyCallback as? TelephonyCallback)?.let { tm?.unregisterTelephonyCallback(it) }
            } else {
                phoneStateListener?.let {
                    @Suppress("DEPRECATION")
                    tm?.listen(it, PhoneStateListener.LISTEN_NONE)
                }
            }
        } catch (_: Exception) {
            // Ignore: unregistering a listener that was never fully registered.
        }
        telephonyCallback = null
        phoneStateListener = null
    }

    // While casting, hijack the hardware VOLUME_UP/DOWN keys: forward each press
    // to Dart (which nudges the TV's cast volume) and CONSUME the event so the
    // system volume UI / phone volume never changes. VOLUME_MUTE and every other
    // key — and all keys when not casting — fall through to super unchanged.
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        remoteKeys?.onKeyEvent(event)
        if (castingActive &&
            (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP ||
                event.keyCode == KeyEvent.KEYCODE_VOLUME_DOWN)
        ) {
            if (event.action == KeyEvent.ACTION_DOWN) {
                val up = event.keyCode == KeyEvent.KEYCODE_VOLUME_UP
                runOnUiThread {
                    hwVolumeMethodChannel?.invokeMethod(
                        "onVolumeKey",
                        mapOf("dir" to if (up) "up" else "down"),
                    )
                }
            }
            // Consume both DOWN and UP so the OS never applies phone volume.
            return true
        }
        return super.dispatchKeyEvent(event)
    }

    // Many TV boxes have no recognizer — Dart hides the mic when this is false.
    private fun isVoiceAvailable(): Boolean = voiceRecognizer() != null

    // The one activity to dictate with. Google TV ships two (the Google app and
    // Speech Services) and an implicit intent opens "Complete action using".
    // Order: the one the user made the default, Google's, any system one, or the
    // only one there is.
    private fun voiceRecognizer(): ComponentName? {
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
        val found = packageManager
            .queryIntentActivities(intent, PackageManager.MATCH_DEFAULT_ONLY)
            .map { it.activityInfo }
            .filter { it.exported && it.permission == null }
        // With no default this is the system chooser, which is not in the list.
        val default = intent.resolveActivity(packageManager)
        val pick = found.firstOrNull { it.packageName == default?.packageName && it.name == default.className }
            ?: voicePackages.firstNotNullOfOrNull { name -> found.firstOrNull { it.packageName == name } }
            ?: found.firstOrNull { it.applicationInfo.flags and ApplicationInfo.FLAG_SYSTEM != 0 }
            ?: found.singleOrNull()
        return pick?.let { ComponentName(it.packageName, it.name) }
    }

    private val voicePackages = listOf(
        "com.google.android.katniss", // Google app on TV
        "com.google.android.googlequicksearchbox", // Google app on phones
        "com.google.android.tts", // Speech Services
    )

    // Launches the system voice overlay and stores [result] to be completed once
    // by onActivityResult. Uses FREE_FORM (dictation, not command grammar). No
    // RECORD_AUDIO permission is needed: the overlay owns the mic.
    private fun startVoiceSearch(
        locale: String?,
        prompt: String?,
        result: MethodChannel.Result,
    ) {
        val recognizer = voiceRecognizer()
        if (recognizer == null) {
            result.error("unavailable", null, null)
            return
        }
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            component = recognizer
            putExtra(
                RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                RecognizerIntent.LANGUAGE_MODEL_FREE_FORM,
            )
            // The words show up in the overlay while they are being said, where
            // the recognizer supports it.
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            if (!prompt.isNullOrBlank()) {
                putExtra(RecognizerIntent.EXTRA_PROMPT, prompt)
            }
            if (!locale.isNullOrBlank()) {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
            }
        }
        val started = overlayDictation.begin(this, result) { by ->
            try {
                finishActivity(voiceRequestCode)
            } catch (_: Exception) {
            }
            // The engine already moved to [by]: this one would stay below, blank.
            if (by !== this) finish()
        }
        if (!started) {
            result.error("busy", null, null)
            return
        }
        try {
            startActivityForResult(intent, voiceRequestCode)
        } catch (_: Exception) {
            overlayDictation.take(this)
            result.error("unavailable", null, null)
        }
    }

    // Gives up on the dictation in flight and takes its overlay off the screen.
    // Its late onActivityResult finds nobody waiting, and closing brings no text.
    private fun cancelVoiceSearch() {
        val pending = overlayDictation.claim() ?: return
        pending.close(this)
        pending.result.success(null)
    }

    // Google may answer a dictation with a search intent instead of a result,
    // leaving its overlay in front: that text is the answer, once.
    private fun searchEndsDictation(intent: Intent?): Boolean {
        val text = assistantSearch.queryOf(intent) ?: return false
        val now = android.os.SystemClock.elapsedRealtime()
        // Nobody waiting: a plain search, unless the overlay's own result
        // already brought this same text.
        val pending = overlayDictation.claim() ?: return overlayDictation.echoes(text, now)
        tookOverDictation = pending.owner !== this
        pending.close(this)
        overlayDictation.answered(text, now)
        pending.result.success(text)
        return true
    }

    // Text, null when the user closed it, or an error code that
    // VoiceSearchService turns into a message.
    private fun onVoiceResult(resultCode: Int, data: Intent?) {
        val pending = overlayDictation.take(this)
        val text = data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
            ?.firstOrNull()?.takeIf { it.isNotBlank() }
        val now = android.os.SystemClock.elapsedRealtime()
        if (pending == null) {
            // The activity was re-created with the overlay on top. Not when a
            // search intent already answered with this same text.
            if (resultCode == Activity.RESULT_OK && text != null &&
                !overlayDictation.echoes(text, now)
            ) {
                // Also an answer: its search intent, if it comes, is an echo.
                overlayDictation.answered(text, now)
                assistantSearch.onOrphanDictation(text)
            }
            return
        }
        when (resultCode) {
            Activity.RESULT_OK ->
                if (text != null) {
                    overlayDictation.answered(text, now)
                    pending.success(text)
                } else {
                    pending.error("no_match", null, null)
                }
            RecognizerIntent.RESULT_NO_MATCH -> pending.error("no_match", null, null)
            RecognizerIntent.RESULT_NETWORK_ERROR -> pending.error("network", null, null)
            RecognizerIntent.RESULT_AUDIO_ERROR,
            RecognizerIntent.RESULT_CLIENT_ERROR,
            RecognizerIntent.RESULT_SERVER_ERROR -> pending.error("recognizer", null, null)
            else -> pending.success(null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == tvBrowsableRequestCode) {
            onTvBrowsableResult(resultCode)
            return
        }
        if (requestCode == voiceRequestCode) onVoiceResult(resultCode, data)
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (autoPipEnabled && isPipSupported() && !isInPictureInPictureMode) {
            enterPip(lastAspectRatio)
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        pipEventSink?.success(isInPictureInPictureMode)
    }

    // True on real Android TV / leanback devices. Used by Dart as the primary
    // (platform-level) TV signal instead of guessing from screen width.
    private fun isTelevision(): Boolean = TvDevice.isTelevision(this)

    private fun isPipSupported(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        return packageManager.hasSystemFeature(
            android.content.pm.PackageManager.FEATURE_PICTURE_IN_PICTURE
        )
    }

    private fun enterPip(aspect: Rational): Boolean {
        if (!isPipSupported()) return false
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val params = PictureInPictureParams.Builder()
                    .setAspectRatio(aspect)
                    .build()
                enterPictureInPictureMode(params)
            } else {
                false
            }
        } catch (_: IllegalStateException) {
            false
        } catch (_: IllegalArgumentException) {
            false
        }
    }

    // Android requires the PiP aspect ratio to be between ~0.418 and ~2.39.
    private fun clampAspect(r: Rational): Rational {
        val value = r.toFloat()
        return when {
            value < 0.42f -> Rational(42, 100)
            value > 2.39f -> Rational(239, 100)
            else -> r
        }
    }

    private companion object {
        val overlayDictation = OverlayDictation<MethodChannel.Result>()
        var dartHandlesBack = false
    }
}
