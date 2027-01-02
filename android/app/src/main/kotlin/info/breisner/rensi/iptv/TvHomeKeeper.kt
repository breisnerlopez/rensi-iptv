package info.breisner.rensi.iptv

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.util.AtomicFile
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * The threads of the TV home screen. They belong to the process, not to the
 * activity: BACK destroys that one while Dart may still have something to
 * publish or, worse, to take off the screen.
 */
object TvHomeThreads {
    /** One at a time: every operation reads the provider's rows and writes. */
    val provider: ThreadPoolExecutor = single()

    /** Downloads take seconds and must not hold up the ones above. */
    val posters: ThreadPoolExecutor = single()

    private fun single() = ThreadPoolExecutor(1, 1, 30, TimeUnit.SECONDS, LinkedBlockingQueue())
        .apply { allowCoreThreadTimeOut(true) }
}

/**
 * [TvHomePublisher] plus a record on disk of what should be published
 * ([TvHomeSnapshot]). The record is written *before* the provider, so whatever
 * is interrupted (the process killed, a provider that fails) is finished by the
 * next [republish]: some minutes later after a failure, every six hours, or
 * when the launcher asks for it.
 *
 * That needs neither Flutter nor the network: what Rensi publishes only changes
 * when the app itself changes it, and each change ends up here. If the app is
 * alive the periodic job asks it to read its database again instead
 * ([TvHomeJobService.askWhileAlive]).
 *
 * Call it on [TvHomeThreads.provider] only.
 */
class TvHomeKeeper(private val context: Context) {
    val publisher = TvHomePublisher(context)

    fun syncChannel(
        key: String,
        name: String,
        appLink: String,
        programs: List<Map<String, Any?>>,
        replaces: List<String>,
    ): Int {
        // Dart may not know yet of a playlist that is gone.
        val allowed = load()?.allowed(programs) ?: programs
        return keeping({
            it.withRow(key, TvHomeSnapshot.Row(name, appLink, replaces, allowed))
        }) {
            if (allowed.isEmpty() && programs.isNotEmpty()) {
                publisher.clearChannel(key, replaces)
                0
            } else {
                publisher.syncChannel(key, name, appLink, allowed, replaces)
            }
        }
    }

    fun removeChannel(key: String): Boolean =
        keeping({ it.withoutRows(listOf(key)) }) { publisher.removeChannel(key) }

    fun clearChannel(key: String, replaces: List<String>): Boolean =
        keeping({ it.withoutRows(replaces + key) }) { publisher.clearChannel(key, replaces) }

    fun syncWatchNext(items: List<Map<String, Any?>>, purge: Boolean): Int {
        val allowed = load()?.allowed(items) ?: items
        return keeping({ it.withWatchNext(if (purge) emptyList() else allowed) }) {
            publisher.syncWatchNext(allowed, purge)
        }
    }

    /** The user opened [playlist]: its cards are welcome again. */
    fun playlistOpened(playlist: String): Boolean {
        val snapshot = load() ?: return false
        if (snapshot.closed || playlist in snapshot.deleted) save(snapshot.opened(playlist))
        return true
    }

    /**
     * Takes the cards of [withdrawal] off the home screen, now and without
     * asking Dart what remains.
     */
    fun withdraw(withdrawal: TvHomeWithdrawal): Boolean {
        if (!publisher.isSupported()) return false
        val before = load()
        if (before == null) {
            // Published by a version that kept no record: there is no telling
            // which cards these are. All of them go; the next sync fills in.
            return keeping({ it.without(withdrawal) }) {
                for (key in TvHomeRules.ROW_KEYS) publisher.clearChannel(key)
                withdrawal.forgets?.let(publisher::forgetRemovedResume)
                publisher.syncWatchNext(emptyList(), purge = withdrawal.allResume)
                true
            }
        }
        val after = before.without(withdrawal)
        return keeping({ after }) {
            withdrawal.forgets?.let(publisher::forgetRemovedResume)
            publish(after, purge = withdrawal.allResume)
            true
        }
    }

    /**
     * Puts back what should be published, except what Dart's preferences say by
     * now that should not. False if nothing is known. [updated]: the app has
     * just been replaced by another version, whose rules the cards of the old
     * one may not be ready for (TvHomeWithdrawal.unkeyedChannels).
     */
    fun republish(updated: Boolean = false): Boolean {
        if (!publisher.isSupported()) return false
        val recorded = load() ?: return false
        // Not marked as closed: only what is opened next could undo it.
        val snapshot = recorded.without(TvHomeRules.forbidden(dartPreferences(context))).let {
            if (updated) it.without(TvHomeWithdrawal(unkeyedChannels = true)) else it
        }.let {
            TvHomeSnapshot(it.rows, it.watchNext, it.deleted, recorded.closed)
        }
        val cards = snapshot.rows.values.flatMap { it.programs } + snapshot.watchNext
        TvPosterCache(context).keep(cards.mapNotNull { it["poster"] as? String })
        return keeping({ snapshot }) {
            publish(snapshot, purge = false)
            TvHomeJobService.settled(context)
            true
        }
    }

    private fun publish(snapshot: TvHomeSnapshot, purge: Boolean) {
        for ((key, row) in snapshot.rows) {
            publisher.syncChannel(key, row.name, row.appLink, row.programs, row.replaces)
        }
        for (key in TvHomeRules.ROW_KEYS - snapshot.rows.keys) publisher.clearChannel(key)
        publisher.syncWatchNext(snapshot.watchNext, purge)
    }

    private fun <T> keeping(change: (TvHomeSnapshot) -> TvHomeSnapshot, write: () -> T): T {
        if (publisher.isSupported()) {
            try {
                save(change(load() ?: TvHomeSnapshot()))
            } catch (t: java.io.IOException) {
                // A full disk must not keep on screen what has to leave it. The
                // old record goes too: it would bring that back.
                file.delete()
                TvHomePublisher.recordError("record", t)
            }
            TvHomeJobService.schedule(context)
        }
        try {
            return write()
        } catch (t: Throwable) {
            TvHomeJobService.scheduleRetry(context)
            throw t
        }
    }

    private val file = AtomicFile(File(context.filesDir, "tvhome_snapshot.json"))

    private fun load(): TvHomeSnapshot? = try {
        TvHomeSnapshot.parse(String(file.readFully(), Charsets.UTF_8))
    } catch (_: java.io.IOException) {
        null
    }

    private fun save(snapshot: TvHomeSnapshot) {
        val out = file.startWrite()
        try {
            out.write(snapshot.toJson().toByteArray(Charsets.UTF_8))
            file.finishWrite(out)
        } catch (t: Throwable) {
            file.failWrite(out)
            throw t
        }
    }
}

/**
 * Every six hours brings the home screen up to date: from the database if the app
 * is alive, else with [TvHomeKeeper.republish]. The latter also soon after a
 * failure, less and less often ([TvHomeRules.retryDelayMinutes]).
 */
class TvHomeJobService : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        val dart = live
        if (params.jobId == PERIODIC_ID && dart != null) {
            ask(dart) { done -> if (done) jobFinished(params, false) else republish(params) }
        } else {
            republish(params)
        }
        return true
    }

    private fun republish(params: JobParameters) {
        val app = applicationContext
        TvHomeThreads.provider.execute {
            if (params.jobId == RETRY_ID) retryStarted(app)
            try {
                TvHomeKeeper(app).republish()
            } catch (t: Throwable) {
                TvHomePublisher.recordError("republish", t)
            }
            jobFinished(params, false)
        }
    }

    /** On the main thread, like every job. [then] is called there, once. */
    private fun ask(dart: MethodChannel, then: (Boolean) -> Unit) {
        val answered = AtomicBoolean()
        fun answer(done: Boolean) {
            if (answered.compareAndSet(false, true)) then(done)
        }
        // An engine that is gone never answers.
        Handler(Looper.getMainLooper()).postDelayed({ answer(false) }, ANSWER_MS)
        dart.invokeMethod("resync", null, object : MethodChannel.Result {
            override fun success(result: Any?) = answer(result == true)
            override fun error(code: String, message: String?, details: Any?) = answer(false)
            override fun notImplemented() = answer(false)
        })
    }

    // What was cut short is still on record for the next time.
    override fun onStopJob(params: JobParameters): Boolean = false

    companion object {
        // Far from the ids of the plugins that also schedule jobs.
        private const val PERIODIC_ID = 0x54560001
        private const val RETRY_ID = 0x54560002
        private const val EVERY_MS = 6L * 60 * 60 * 1000

        // More than Dart waits for the artwork.
        private const val ANSWER_MS = 45_000L

        /** The engine outlives the activity, and so does this. */
        @Volatile
        private var live: MethodChannel? = null

        /** [dart] answers "resync" from now on. */
        fun askWhileAlive(dart: MethodChannel) {
            live = dart
        }

        fun schedule(context: Context) = guarded(context) { jobs ->
            // Scheduling it again would start the six hours over.
            if (jobs.allPendingJobs.none { it.id == PERIODIC_ID }) {
                jobs.schedule(
                    JobInfo.Builder(PERIODIC_ID, ComponentName(context, TvHomeJobService::class.java))
                        .setPeriodic(EVERY_MS)
                        .setPersisted(true)
                        .build(),
                )
            }
        }

        /** One retry at a time, however many writes fail meanwhile. */
        fun scheduleRetry(context: Context) = guarded(context) { jobs ->
            val failed = retries(context).getInt(FAILED, 0)
            val wait = TvHomeRules.retryDelayMinutes(failed)?.let { it * 60 * 1000 }
            if (wait != null && retries(context).getInt(SCHEDULED, -1) != failed) {
                val job = JobInfo.Builder(RETRY_ID, ComponentName(context, TvHomeJobService::class.java))
                    .setMinimumLatency(wait)
                    .setOverrideDeadline(2 * wait)
                    .build()
                if (jobs.schedule(job) == JobScheduler.RESULT_SUCCESS) {
                    retries(context).edit().putInt(SCHEDULED, failed).apply()
                }
            }
        }

        /** Everything was written: nothing to retry, nor failures to count. */
        fun settled(context: Context) = guarded(context) { jobs ->
            if (retries(context).all.isNotEmpty()) {
                retries(context).edit().clear().apply()
                jobs.cancel(RETRY_ID)
            }
        }

        /** The user opened the app: worth trying from the start again. */
        fun appOpened(context: Context) = settled(context)

        // Counted before trying: a retry that kills the process counts too.
        private fun retryStarted(context: Context) {
            val store = retries(context)
            store.edit().putInt(FAILED, store.getInt(FAILED, 0) + 1).commit()
        }

        private fun retries(context: Context) =
            context.getSharedPreferences("tvhome_retry", Context.MODE_PRIVATE)

        private const val FAILED = "failed"
        private const val SCHEDULED = "scheduled"

        private fun guarded(context: Context, work: (JobScheduler) -> Unit) {
            try {
                (context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler)
                    ?.let(work)
            } catch (t: Throwable) {
                TvHomePublisher.recordError("schedule", t)
            }
        }
    }
}

/**
 * The launcher asks the app to fill in its rows: after installing it, or when
 * the launcher lost its data. With nothing on record yet (first installation)
 * there is nothing to show until a playlist is added.
 *
 * Also after the app is updated and when the TV starts, without waiting for the
 * six hours: a new version may forbid what the old one published (the app
 * behind its PIN, a locked channel), and [TvHomeKeeper.republish] takes it off.
 */
class TvHomeInitReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action !in ACTIONS) return
        val app = context.applicationContext
        val pending = goAsync()
        TvHomeThreads.provider.execute {
            try {
                TvHomeKeeper(app).republish(
                    updated = intent.action == Intent.ACTION_MY_PACKAGE_REPLACED,
                )
            } catch (t: Throwable) {
                TvHomePublisher.recordError("initialize", t)
            } finally {
                pending.finish()
            }
        }
    }

    private companion object {
        val ACTIONS = setOf(
            "android.media.tv.action.INITIALIZE_PROGRAMS",
            Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_BOOT_COMPLETED,
        )
    }
}
