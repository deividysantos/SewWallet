package com.sewwallet.sewwallet

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.view.View
import android.widget.RemoteViews
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale

/**
 * Notificação dos vencimentos. Um item: texto simples com "Marcar como pago" (despesa em conta).
 * Vários: notificação expandida com a lista (data colorida, descrição, valor) e o total.
 */
object ReminderNotifier {
    private const val CHANNEL = "reminders"
    const val NOTIFICATION_ID = 4201
    private const val MAX_ROWS = 6

    private const val COLOR_OVERDUE = 0xFFAE4029.toInt() // tijolo
    private const val COLOR_TODAY = 0xFFB8612A.toInt() // cobre
    private const val COLOR_LATER = 0xFF2E6A6E.toInt() // petróleo

    private fun manager(ctx: Context) = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    private fun ensureChannel(ctx: Context) {
        if (Build.VERSION.SDK_INT < 26) return
        val m = manager(ctx)
        if (m.getNotificationChannel(CHANNEL) != null) return
        m.createNotificationChannel(
            NotificationChannel(CHANNEL, "Lembretes de vencimento", NotificationManager.IMPORTANCE_DEFAULT).apply {
                description = "O que vence nos próximos dias e o que atrasou"
                enableLights(true)
                lightColor = COLOR_TODAY
            },
        )
    }

    @Suppress("DEPRECATION")
    private fun builder(ctx: Context): Notification.Builder {
        ensureChannel(ctx)
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, CHANNEL) else Notification.Builder(ctx)
        return b.setSmallIcon(R.drawable.ic_stat_sewwallet)
            .setColor(COLOR_TODAY)
            .setAutoCancel(true)
            .setContentIntent(openApp(ctx, "transactions", 1))
    }

    fun openApp(ctx: Context, action: String?, requestCode: Int): PendingIntent {
        val intent = Intent(ctx, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        if (action != null) intent.putExtra(MainActivity.EXTRA_ACTION, action)
        return PendingIntent.getActivity(
            ctx,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun canNotify(ctx: Context): Boolean =
        Build.VERSION.SDK_INT < 24 || manager(ctx).areNotificationsEnabled()

    /** Mensagem simples (teste, erro de conexão, login vencido). */
    fun showMessage(ctx: Context, title: String, text: String) {
        if (!canNotify(ctx)) return
        manager(ctx).notify(
            NOTIFICATION_ID,
            builder(ctx).setContentTitle(title).setContentText(text).setStyle(Notification.BigTextStyle().bigText(text)).build(),
        )
    }

    private val iso = SimpleDateFormat("yyyy-MM-dd", Locale.US)
    private val ddmm = SimpleDateFormat("dd/MM", Locale("pt", "BR"))
    private val weekday = SimpleDateFormat("EEE", Locale("pt", "BR"))

    /** Diferença em dias entre duas datas AAAA-MM-DD. */
    private fun daysBetween(from: String, to: String): Int = try {
        val a = Calendar.getInstance().apply { time = iso.parse(from)!! }
        val b = Calendar.getInstance().apply { time = iso.parse(to)!! }
        Math.round((b.timeInMillis - a.timeInMillis) / 86_400_000.0).toInt()
    } catch (_: Exception) {
        0
    }

    /** "Atrasado 3d", "Hoje", "Amanhã", "Sex 21/11". */
    private fun whenLabel(date: String, today: String): String {
        val d = daysBetween(today, date)
        return when {
            d < 0 -> "Atrasado ${-d}d"
            d == 0 -> "Hoje"
            d == 1 -> "Amanhã"
            else -> try {
                val dt = iso.parse(date)!!
                "${weekday.format(dt).replace(".", "").replaceFirstChar { it.uppercase() }} ${ddmm.format(dt)}"
            } catch (_: Exception) {
                date
            }
        }
    }

    private fun colorFor(date: String, today: String): Int {
        val d = daysBetween(today, date)
        return if (d < 0) COLOR_OVERDUE else if (d == 0) COLOR_TODAY else COLOR_LATER
    }

    /** Mostra a notificação do dia. Retorna se mostrou algo. */
    fun show(ctx: Context, body: JSONObject, force: Boolean): Boolean {
        if (!canNotify(ctx)) return false
        val items = body.optJSONArray("items") ?: return false
        val count = body.optInt("count", items.length())
        val today = body.optString("today")
        val days = body.optInt("days", 3)
        if (count == 0) {
            if (force) {
                val horizon = when (days) {
                    0 -> "hoje"
                    1 -> "hoje nem amanhã"
                    else -> "nos próximos $days dias"
                }
                showMessage(ctx, "Tudo em dia", "Nada para pagar $horizon e nada atrasado.")
                return true
            }
            manager(ctx).cancel(NOTIFICATION_ID)
            return false
        }

        val total = body.optLong("total")
        val overdue = body.optInt("overdueCount")
        val dueToday = body.optInt("dueTodayCount")

        if (count == 1) {
            val it = items.getJSONObject(0)
            val label = whenLabel(it.optString("date"), today)
            val title = when {
                label.startsWith("Atrasado") -> "Atrasado: ${it.optString("description")}"
                label == "Hoje" -> "Vence hoje: ${it.optString("description")}"
                label == "Amanhã" -> "Vence amanhã: ${it.optString("description")}"
                else -> "Vence ${label.lowercase()}: ${it.optString("description")}"
            }
            val account = it.optString("account").takeIf { a -> a.isNotEmpty() && a != "null" }
            val text = listOfNotNull(SewApi.money(it.optLong("amount")), account).joinToString(" · ")
            val b = builder(ctx)
                .setContentTitle(title)
                .setContentText(text)
                .setColor(colorFor(it.optString("date"), today))
                .setStyle(Notification.BigTextStyle().bigText(text))
            if (it.optString("kind") == "transaction") {
                b.addAction(
                    Notification.Action.Builder(
                        null,
                        "Marcar como pago",
                        ReminderActionReceiver.markPaidIntent(ctx, it.optString("id")),
                    ).build(),
                )
            }
            b.addAction(Notification.Action.Builder(null, "Ver lançamentos", openApp(ctx, "transactions", 2)).build())
            manager(ctx).notify(NOTIFICATION_ID, b.build())
            return true
        }

        // Vários: cabeçalho com o total e uma lista desenhada (RemoteViews).
        val title = when {
            overdue > 0 && overdue == count -> "$count contas atrasadas"
            else -> "$count contas a pagar"
        } + " · " + SewApi.money(total)
        val parts = listOfNotNull(
            if (overdue > 0) "$overdue atrasada${if (overdue > 1) "s" else ""}" else null,
            if (dueToday > 0) "$dueToday hoje" else null,
            (count - overdue - dueToday).takeIf { it > 0 }?.let { "$it nos próximos dias" },
        )
        val summary = parts.joinToString(" · ")

        val b = builder(ctx)
            .setContentTitle(title)
            .setContentText(summary)
            .setColor(if (overdue > 0) COLOR_OVERDUE else COLOR_TODAY)
            .setNumber(count)
            .addAction(Notification.Action.Builder(null, "Ver lançamentos", openApp(ctx, "transactions", 2)).build())

        if (Build.VERSION.SDK_INT >= 24) {
            val big = RemoteViews(ctx.packageName, R.layout.notification_reminders)
            big.setTextViewText(R.id.reminder_header, title)
            big.removeAllViews(R.id.reminder_rows)
            val shown = minOf(items.length(), MAX_ROWS)
            for (i in 0 until shown) {
                val it = items.getJSONObject(i)
                val row = RemoteViews(ctx.packageName, R.layout.notification_reminder_row)
                val date = it.optString("date")
                row.setTextViewText(R.id.row_when, whenLabel(date, today))
                row.setTextColor(R.id.row_when, colorFor(date, today))
                row.setTextViewText(R.id.row_desc, it.optString("description"))
                val account = it.optString("account").takeIf { a -> a.isNotEmpty() && a != "null" }
                if (account != null) {
                    row.setTextViewText(R.id.row_sub, account)
                    row.setViewVisibility(R.id.row_sub, View.VISIBLE)
                } else {
                    row.setViewVisibility(R.id.row_sub, View.GONE)
                }
                row.setTextViewText(R.id.row_amount, SewApi.money(it.optLong("amount")))
                // Atrasado em vermelho; o resto fica na cor de texto do tema (claro ou escuro).
                if (daysBetween(today, date) < 0) row.setTextColor(R.id.row_amount, COLOR_OVERDUE)
                big.addView(R.id.reminder_rows, row)
            }
            val more = count - shown
            big.setTextViewText(
                R.id.reminder_footer,
                (if (more > 0) "+ $more outra${if (more > 1) "s" else ""} · " else "") + "Total ${SewApi.money(total)}",
            )
            b.setStyle(Notification.DecoratedCustomViewStyle())
            b.setCustomBigContentView(big)
        } else {
            val inbox = Notification.InboxStyle().setSummaryText("Total ${SewApi.money(total)}")
            for (i in 0 until minOf(items.length(), MAX_ROWS)) {
                val it = items.getJSONObject(i)
                inbox.addLine(
                    "${whenLabel(it.optString("date"), today)}  ${it.optString("description")}  " +
                        SewApi.money(it.optLong("amount")),
                )
            }
            b.setStyle(inbox)
        }
        manager(ctx).notify(NOTIFICATION_ID, b.build())
        return true
    }
}
