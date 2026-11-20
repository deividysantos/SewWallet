package com.sewwallet.sewwallet

import android.content.Context
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import org.json.JSONObject
import java.util.Calendar
import java.util.concurrent.TimeUnit

/**
 * Busca na API o que vence (GET /reminders), guarda para o widget e, no horário escolhido,
 * mostra a notificação. Roda pelo WorkManager, com o app fechado.
 *
 * Entrada: notify (mostrar a notificação do dia), force (mostrar mesmo sem nada vencendo / já
 * avisado hoje: botão "Mostrar agora").
 */
class ReminderWorker(ctx: Context, params: WorkerParameters) : Worker(ctx, params) {

    override fun doWork(): Result {
        val ctx = applicationContext
        val notify = inputData.getBoolean(KEY_NOTIFY, false)
        val force = inputData.getBoolean(KEY_FORCE, false)
        val fp = BankNotificationService.flutterPrefs(ctx)
        val days = fp.getLong("flutter.reminders.days", 3L).toInt()

        if (!SewApi.hasSession(ctx)) {
            WidgetCache.saveLoggedOut(ctx)
            BalanceWidget.updateAll(ctx)
            if (force) ReminderNotifier.showMessage(ctx, "Entre no SewWallet", "Faça login no app para receber os lembretes.")
            return Result.success()
        }

        val r = SewApi.request(ctx, "GET", "/reminders?days=$days")
        if (r.ok && r.body != null) {
            WidgetCache.save(ctx, r.body)
        } else {
            WidgetCache.markError(ctx, if (r.code == 401) "Entre no app de novo" else "Sem conexão com o servidor")
        }
        BalanceWidget.updateAll(ctx)

        if (notify || force) {
            val enabled = fp.getBoolean("flutter.reminders.enabled", false)
            if (!force && !enabled) return Result.success()
            when {
                r.ok && r.body != null -> {
                    val today = r.body.optString("today")
                    val native = BankNotificationService.nativePrefs(ctx)
                    if (force || native.getString(KEY_LAST_DAY, null) != today) {
                        val shown = ReminderNotifier.show(ctx, r.body, force)
                        if (shown && !force) native.edit().putString(KEY_LAST_DAY, today).apply()
                    }
                }
                force && r.code == 401 ->
                    ReminderNotifier.showMessage(ctx, "Entre no SewWallet", "O login venceu. Abra o app e entre de novo.")
                force -> ReminderNotifier.showMessage(
                    ctx,
                    "Servidor fora do ar",
                    "Não consegui buscar os vencimentos. O Tailscale está ligado?",
                )
                // Aviso do dia sem conexão: tenta de novo (o WorkManager espera um pouco).
                else -> return if (runAttemptCount < 3) Result.retry() else Result.success()
            }
        }
        return Result.success()
    }

    companion object {
        const val KEY_NOTIFY = "notify"
        const val KEY_FORCE = "force"
        private const val KEY_LAST_DAY = "reminders.lastDay"
        private const val KEY_SIGNATURE = "reminders.signature"
        private const val WORK_DAILY = "sewwallet.reminders.daily"
        private const val WORK_NOW = "sewwallet.reminders.now"

        private fun networkConstraint() =
            Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()

        /** Milissegundos até o próximo hh:mm (amanhã, se já passou hoje). */
        private fun delayUntil(hour: Int, minute: Int): Long {
            val now = Calendar.getInstance()
            val next = (now.clone() as Calendar).apply {
                set(Calendar.HOUR_OF_DAY, hour)
                set(Calendar.MINUTE, minute)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
                if (!after(now)) add(Calendar.DAY_OF_MONTH, 1)
            }
            return next.timeInMillis - now.timeInMillis
        }

        /**
         * Agenda (ou cancela) o aviso diário conforme a configuração salva pelo app.
         * Só reagenda se a configuração mudou, para não empurrar o horário a cada abertura do app.
         */
        fun schedule(ctx: Context) {
            val fp = BankNotificationService.flutterPrefs(ctx)
            val native = BankNotificationService.nativePrefs(ctx)
            val wm = WorkManager.getInstance(ctx)
            val enabled = fp.getBoolean("flutter.reminders.enabled", false)
            val hour = fp.getLong("flutter.reminders.hour", 9L).toInt()
            val minute = fp.getLong("flutter.reminders.minute", 0L).toInt()
            if (!enabled) {
                wm.cancelUniqueWork(WORK_DAILY)
                native.edit().remove(KEY_SIGNATURE).apply()
                return
            }
            val signature = "$hour:$minute"
            val scheduled = try {
                wm.getWorkInfosForUniqueWork(WORK_DAILY).get().any { !it.state.isFinished }
            } catch (_: Exception) {
                false
            }
            if (scheduled && native.getString(KEY_SIGNATURE, null) == signature) return

            val request = PeriodicWorkRequestBuilder<ReminderWorker>(24, TimeUnit.HOURS)
                .setInitialDelay(delayUntil(hour, minute), TimeUnit.MILLISECONDS)
                .setConstraints(networkConstraint())
                .setInputData(workDataOf(KEY_NOTIFY to true))
                .build()
            wm.enqueueUniquePeriodicWork(WORK_DAILY, ExistingPeriodicWorkPolicy.CANCEL_AND_REENQUEUE, request)
            native.edit().putString(KEY_SIGNATURE, signature).apply()
        }

        /** Busca agora: só atualiza o widget, ou ([force]) também mostra a notificação. */
        fun runNow(ctx: Context, force: Boolean = false) {
            val request = OneTimeWorkRequestBuilder<ReminderWorker>()
                .setInputData(workDataOf(KEY_FORCE to force))
                .apply { if (!force) setConstraints(networkConstraint()) }
                .build()
            WorkManager.getInstance(ctx).enqueueUniqueWork(
                if (force) "$WORK_NOW.force" else WORK_NOW,
                ExistingWorkPolicy.REPLACE,
                request,
            )
        }
    }
}

/** Últimos dados buscados, para o widget desenhar sem rede. */
object WidgetCache {
    private const val KEY = "widget.cache"

    fun save(ctx: Context, body: JSONObject) {
        body.put("savedAt", System.currentTimeMillis())
        body.remove("error")
        BankNotificationService.nativePrefs(ctx).edit().putString(KEY, body.toString()).apply()
    }

    fun markError(ctx: Context, message: String) {
        val cur = load(ctx) ?: JSONObject()
        cur.put("error", message)
        BankNotificationService.nativePrefs(ctx).edit().putString(KEY, cur.toString()).apply()
    }

    fun saveLoggedOut(ctx: Context) {
        BankNotificationService.nativePrefs(ctx).edit()
            .putString(KEY, JSONObject().put("loggedOut", true).toString()).apply()
    }

    fun load(ctx: Context): JSONObject? = try {
        BankNotificationService.nativePrefs(ctx).getString(KEY, null)?.let { JSONObject(it) }
    } catch (_: Exception) {
        null
    }
}
