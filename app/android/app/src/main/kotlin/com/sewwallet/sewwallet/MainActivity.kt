package com.sewwallet.sewwallet

import android.Manifest
import android.app.NotificationManager
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        /** Ação pedida por quem abriu o app (widget, notificação): expense, income, transactions. */
        const val EXTRA_ACTION = "sewwallet.action"
        private const val REQUEST_NOTIFICATIONS = 4301
    }

    private var deviceChannel: MethodChannel? = null
    private var pendingAction: String? = null
    private var permissionResult: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        // Recriada (girou a tela etc.): a ação do intent já foi usada.
        if (savedInstanceState == null) pendingAction = intent?.getStringExtra(EXTRA_ACTION)
        super.onCreate(savedInstanceState)
    }

    /** App já aberto: manda a ação direto para o Flutter. */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val action = intent.getStringExtra(EXTRA_ACTION) ?: return
        val channel = deviceChannel
        if (channel == null) pendingAction = action else channel.invokeMethod("launchAction", action)
    }

    private fun notificationsAllowed(): Boolean {
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return false
        return (getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).areNotificationsEnabled()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQUEST_NOTIFICATIONS) {
            permissionResult?.success(notificationsAllowed())
            permissionResult = null
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Canal da leitura de notificações (ver BankNotificationService).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "sewwallet/notifications").setMethodCallHandler { call, result ->
            val ctx = applicationContext
            when (call.method) {
                "isGranted" -> {
                    val enabled = Settings.Secure.getString(contentResolver, "enabled_notification_listeners") ?: ""
                    result.success(enabled.split(':').any { it.startsWith("$packageName/") })
                }
                "openSettings" -> {
                    startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(null)
                }
                "openAppDetails" -> {
                    startActivity(
                        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                    )
                    result.success(null)
                }
                "queueSize" -> result.success(BankNotificationService.queueSize(ctx))
                "log" -> result.success(BankNotificationService.log(ctx))
                "seenApps" -> result.success(BankNotificationService.seen(ctx))
                "flush" -> Thread {
                    val sent = BankNotificationService.flush(ctx)
                    runOnUiThread { result.success(sent) }
                }.start()
                else -> result.notImplemented()
            }
        }

        // Atualização do app sem loja: versão instalada, pasta do download e abrir o instalador.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "sewwallet/update").setMethodCallHandler { call, result ->
            when (call.method) {
                "version" -> {
                    val info = packageManager.getPackageInfo(packageName, 0)
                    val code = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else @Suppress("DEPRECATION") info.versionCode.toLong()
                    result.success(mapOf("name" to info.versionName, "code" to code))
                }
                "downloadDir" -> {
                    val dir = File(cacheDir, "updates").apply { mkdirs() }
                    // Sobras de downloads anteriores.
                    dir.listFiles()?.forEach { it.delete() }
                    result.success(dir.absolutePath)
                }
                "install" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("args", "Faltou o caminho do APK", null)
                    } else if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
                        // Permissão "instalar apps desconhecidos" ainda não liberada para o SewWallet.
                        startActivity(
                            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                        )
                        result.success("needsPermission")
                    } else {
                        val uri = FileProvider.getUriForFile(this, "$packageName.updates", File(path))
                        startActivity(
                            Intent(Intent.ACTION_VIEW)
                                .setDataAndType(uri, "application/vnd.android.package-archive")
                                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK),
                        )
                        result.success("started")
                    }
                }
                else -> result.notImplemented()
            }
        }

        // Lembretes de vencimento, widget e atalhos (ver ReminderWorker, BalanceWidget).
        val device = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "sewwallet/device")
        deviceChannel = device
        device.setMethodCallHandler { call, result ->
            val ctx = applicationContext
            when (call.method) {
                "takeLaunchAction" -> {
                    result.success(pendingAction)
                    pendingAction = null
                }
                "scheduleReminders" -> {
                    Thread { ReminderWorker.schedule(ctx) }.start()
                    result.success(null)
                }
                "notificationsAllowed" -> result.success(notificationsAllowed())
                "requestNotificationPermission" -> {
                    if (notificationsAllowed()) {
                        result.success(true)
                    } else if (Build.VERSION.SDK_INT >= 33 &&
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                    ) {
                        permissionResult?.success(false)
                        permissionResult = result
                        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_NOTIFICATIONS)
                    } else {
                        // Permissão dada, mas notificações desligadas nas configurações do app.
                        openNotificationSettings()
                        result.success(false)
                    }
                }
                "openNotificationSettings" -> {
                    openNotificationSettings()
                    result.success(null)
                }
                "testReminder" -> {
                    ReminderWorker.runNow(ctx, force = true)
                    result.success(null)
                }
                "refreshWidget" -> {
                    ReminderWorker.runNow(ctx)
                    result.success(null)
                }
                "pinWidget" -> {
                    val manager = AppWidgetManager.getInstance(ctx)
                    if (Build.VERSION.SDK_INT >= 26 && manager.isRequestPinAppWidgetSupported) {
                        result.success(manager.requestPinAppWidget(ComponentName(ctx, BalanceWidget::class.java), null, null))
                    } else {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun openNotificationSettings() {
        val intent = if (Build.VERSION.SDK_INT >= 26) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
        } else {
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
        }
        startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        deviceChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
