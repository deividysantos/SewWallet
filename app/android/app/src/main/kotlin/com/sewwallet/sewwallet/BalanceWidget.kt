package com.sewwallet.sewwallet

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Widget da tela inicial: saldo das contas hoje e no fim do mês, o que vence nos próximos dias
 * e atalhos para lançar despesa/receita. Desenha a partir do cache (WidgetCache) e pede uma
 * atualização ao ReminderWorker, que busca na API e redesenha.
 */
class BalanceWidget : AppWidgetProvider() {

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        render(context, manager, ids)
        ReminderWorker.runNow(context)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == ACTION_REFRESH) {
            WidgetCache.markError(context, "Atualizando…")
            updateAll(context)
            ReminderWorker.runNow(context)
        }
    }

    companion object {
        const val ACTION_REFRESH = "com.sewwallet.sewwallet.WIDGET_REFRESH"

        fun updateAll(ctx: Context) {
            val manager = AppWidgetManager.getInstance(ctx)
            val ids = manager.getAppWidgetIds(ComponentName(ctx, BalanceWidget::class.java))
            if (ids.isNotEmpty()) render(ctx, manager, ids)
        }

        private fun render(ctx: Context, manager: AppWidgetManager, ids: IntArray) {
            val views = build(ctx)
            for (id in ids) manager.updateAppWidget(id, views)
        }

        private fun build(ctx: Context): RemoteViews {
            val v = RemoteViews(ctx.packageName, R.layout.widget_balance)
            val cache = WidgetCache.load(ctx)

            v.setOnClickPendingIntent(R.id.widget_root, ReminderNotifier.openApp(ctx, null, 10))
            v.setOnClickPendingIntent(R.id.widget_expense, ReminderNotifier.openApp(ctx, "expense", 11))
            v.setOnClickPendingIntent(R.id.widget_income, ReminderNotifier.openApp(ctx, "income", 12))
            v.setOnClickPendingIntent(R.id.widget_due, ReminderNotifier.openApp(ctx, "transactions", 13))
            v.setOnClickPendingIntent(
                R.id.widget_refresh,
                PendingIntent.getBroadcast(
                    ctx,
                    14,
                    Intent(ctx, BalanceWidget::class.java).setAction(ACTION_REFRESH),
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                ),
            )

            if (cache == null || cache.optBoolean("loggedOut")) {
                v.setTextViewText(R.id.widget_balance, "—")
                v.setTextViewText(R.id.widget_month_end, if (cache == null) "Abra o app para carregar" else "Entre no app")
                v.setTextViewText(R.id.widget_due, "")
                v.setViewVisibility(R.id.widget_due, View.GONE)
                v.setTextViewText(R.id.widget_updated, "")
                return v
            }

            val balance = cache.optJSONObject("balance")
            if (balance != null) {
                v.setTextViewText(R.id.widget_balance, SewApi.money(balance.optLong("today")))
                v.setTextViewText(R.id.widget_month_end, "Fim do mês: ${SewApi.money(balance.optLong("monthEnd"))}")
            }

            val count = cache.optInt("count")
            val overdue = cache.optInt("overdueCount")
            val days = cache.optInt("days", 3)
            v.setViewVisibility(R.id.widget_due, View.VISIBLE)
            if (count == 0) {
                v.setTextViewText(R.id.widget_due, "✓ Nada a pagar em $days dias")
                v.setTextColor(R.id.widget_due, ctx.getColor(R.color.widget_ok))
            } else {
                val first = cache.optJSONArray("items")?.optJSONObject(0)
                val head = "$count a pagar · ${SewApi.money(cache.optLong("total"))}"
                val detail = when {
                    overdue > 0 -> " · $overdue atrasada${if (overdue > 1) "s" else ""}"
                    first != null -> " · ${first.optString("description")}"
                    else -> ""
                }
                v.setTextViewText(R.id.widget_due, head + detail)
                v.setTextColor(
                    R.id.widget_due,
                    ctx.getColor(if (overdue > 0) R.color.widget_overdue else R.color.widget_due),
                )
            }

            val error = cache.optString("error").takeIf { it.isNotEmpty() }
            val savedAt = cache.optLong("savedAt")
            val time = if (savedAt > 0) SimpleDateFormat("HH:mm", Locale("pt", "BR")).format(Date(savedAt)) else ""
            v.setTextViewText(R.id.widget_updated, error ?: if (time.isNotEmpty()) "às $time" else "")
            return v
        }
    }
}
