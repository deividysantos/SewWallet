package com.sewwallet.sewwallet

import android.content.Context
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.text.NumberFormat
import java.util.Locale

/** Resposta da API: código HTTP (-1 = sem conexão) e o corpo, se veio JSON. */
data class ApiResult(val code: Int, val body: JSONObject?) {
    val ok get() = code in 200..299
}

/**
 * Acesso à API pelo lado nativo (lembretes, widget, ações da notificação), com o servidor e o
 * token que o app Flutter salvou em FlutterSharedPreferences.
 */
object SewApi {
    private val brl: NumberFormat = NumberFormat.getCurrencyInstance(Locale("pt", "BR"))

    fun money(cents: Long): String = brl.format(cents / 100.0).replace(' ', ' ')

    fun hasSession(ctx: Context): Boolean {
        val fp = BankNotificationService.flutterPrefs(ctx)
        return fp.getString("flutter.token", null) != null && fp.getString("flutter.serverUrl", null) != null
    }

    fun request(ctx: Context, method: String, path: String, body: JSONObject? = null): ApiResult {
        val fp = BankNotificationService.flutterPrefs(ctx)
        val token = fp.getString("flutter.token", null) ?: return ApiResult(401, null)
        val server = (fp.getString("flutter.serverUrl", null) ?: return ApiResult(401, null)).trimEnd('/')
        return try {
            val c = URL("$server$path").openConnection() as HttpURLConnection
            c.requestMethod = method
            c.connectTimeout = 15_000
            c.readTimeout = 30_000
            c.setRequestProperty("Accept", "application/json")
            c.setRequestProperty("Authorization", "Bearer $token")
            if (body != null) {
                c.doOutput = true
                c.setRequestProperty("Content-Type", "application/json; charset=utf-8")
                c.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
            }
            val code = c.responseCode
            val stream = if (code in 200..299) c.inputStream else c.errorStream
            val text = stream?.use { it.readBytes().toString(Charsets.UTF_8) } ?: ""
            c.disconnect()
            ApiResult(code, if (text.startsWith("{")) JSONObject(text) else null)
        } catch (_: Exception) {
            ApiResult(-1, null)
        }
    }
}
