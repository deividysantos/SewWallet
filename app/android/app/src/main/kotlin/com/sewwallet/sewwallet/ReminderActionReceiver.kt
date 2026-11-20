package com.sewwallet.sewwallet

import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import org.json.JSONObject

/** Botão "Marcar como pago" da notificação: dá baixa direto na API, sem abrir o app. */
class ReminderActionReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_MARK_PAID) return
        val id = intent.getStringExtra(EXTRA_ID) ?: return
        val ctx = context.applicationContext
        val pending = goAsync()
        Thread {
            try {
                val r = SewApi.request(ctx, "PATCH", "/transactions/$id/status", JSONObject().put("status", "PAID"))
                val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                if (r.ok) {
                    nm.cancel(ReminderNotifier.NOTIFICATION_ID)
                    ReminderWorker.runNow(ctx) // atualiza o widget
                } else {
                    ReminderNotifier.showMessage(
                        ctx,
                        "Não deu para marcar como pago",
                        if (r.code == -1) "Sem conexão com o servidor. Tente pelo app." else "Abra o app e tente de novo.",
                    )
                }
            } finally {
                pending.finish()
            }
        }.start()
    }

    companion object {
        const val ACTION_MARK_PAID = "com.sewwallet.sewwallet.MARK_PAID"
        private const val EXTRA_ID = "transactionId"

        fun markPaidIntent(ctx: Context, transactionId: String): PendingIntent = PendingIntent.getBroadcast(
            ctx,
            transactionId.hashCode(),
            Intent(ctx, ReminderActionReceiver::class.java)
                .setAction(ACTION_MARK_PAID)
                .putExtra(EXTRA_ID, transactionId),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
