package com.spyou.watch_app.download

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Environment
import android.os.IBinder
import android.provider.MediaStore
import android.util.AtomicFile
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.InterruptedIOException
import java.io.OutputStream
import java.util.concurrent.Executors

/** Hosts the HLS worker in a Flutter engine owned by Android's service. */
class HlsDownloadService : Service() {
    private var engine: FlutterEngine? = null
    private var worker: MethodChannel? = null
    private val connectivity by lazy { getSystemService(ConnectivityManager::class.java) }
    private var observingNetwork = false
    private val connectivityCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = networkChanged()
        override fun onLost(network: Network) = networkChanged()
        override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
            networkChanged()
        }
    }

    private fun networkChanged() {
        ContextCompat.getMainExecutor(applicationContext).execute {
            worker?.invokeMethod("command", mapOf("method" to "network", "data" to mapOf("online" to isOnline())))
        }
    }

    private fun isOnline(): Boolean {
        val network = connectivity.activeNetwork ?: return false
        return connectivity.getNetworkCapabilities(network)
            ?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
    }

    private val files = Executors.newSingleThreadExecutor()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (engine != null) return START_STICKY
        try {
            val notificationManager = getSystemService(NotificationManager::class.java)
            if (Build.VERSION.SDK_INT >= 26) {
                notificationManager.createNotificationChannel(
                    NotificationChannel(CHANNEL, "Video downloads", NotificationManager.IMPORTANCE_LOW),
                )
            }
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(NOTIFICATION_ID, notification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(NOTIFICATION_ID, notification())
            }
            active = this
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(applicationContext)
            loader.ensureInitializationComplete(applicationContext, null)
            val flutterEngine = FlutterEngine(applicationContext, null, false)
            engine = flutterEngine
            worker = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WORKER).apply {
                setMethodCallHandler { call, result ->
                    when (call.method) {
                        "event" -> {
                            ui?.invokeMethod("event", call.arguments)
                            result.success(null)
                        }
                        "notification" -> {
                            try {
                                notificationManager.notify(
                                    NOTIFICATION_ID,
                                    notification(call.argument("title"), call.argument("content")),
                                )
                            } catch (_: SecurityException) {
                                // Android can run the FGS when notifications are denied.
                            }
                            result.success(null)
                        }
                        "remux" -> {
                            val input = call.argument<String>("input")
                            val output = call.argument<String>("output")
                            val audio = call.argument<String>("audio")
                            if (input == null || output == null) {
                                result.error("BAD_ARGS", "Missing remux paths", null)
                            } else {
                                files.execute {
                                    val success = TsRemuxer.remux(input, output, audio)
                                    ContextCompat.getMainExecutor(applicationContext).execute {
                                        result.success(success)
                                    }
                                }
                            }
                        }
                        "saf" -> {
                            val input = call.argument<String>("input")
                            val tree = call.argument<String>("tree")
                            if (input == null || tree == null) {
                                result.error("BAD_ARGS", "Missing publication arguments", null)
                            } else {
                                files.execute {
                                    val path = publishToTree(applicationContext, input, tree)
                                    ContextCompat.getMainExecutor(applicationContext).execute {
                                        result.success(path)
                                    }
                                }
                            }
                        }
                        "publicDownloads" -> {
                            val input = call.argument<String>("input")
                            val directory = call.argument<String>("directory")
                            if (input == null || directory == null) {
                                result.error("BAD_ARGS", "Missing publication arguments", null)
                            } else {
                                files.execute {
                                    val path = publishPublic(applicationContext, input, directory)
                                    ContextCompat.getMainExecutor(applicationContext).execute {
                                        result.success(path)
                                    }
                                }
                            }
                        }
                        "online" -> {
                            if (!observingNetwork && Build.VERSION.SDK_INT >= 24) {
                                connectivity.registerDefaultNetworkCallback(connectivityCallback)
                                observingNetwork = true
                            }
                            result.success(Build.VERSION.SDK_INT < 24 || isOnline())
                        }
                        "stop" -> {
                            result.success(null)
                            if (active === this@HlsDownloadService) active = null
                            stopSelf()
                        }
                        else -> result.notImplemented()
                    }
                }
            }
            flutterEngine.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(
                    loader.findAppBundlePath(),
                    "package:watch_app/core/download/download_service.dart",
                    "androidHlsWorker",
                ),
                listOf(getDir("flutter", Context.MODE_PRIVATE).absolutePath),
            )
            return START_STICKY
        } catch (e: Exception) {
            Log.w(TAG, "Service startup failed (${e.javaClass.simpleName})")
            stopSelf()
            return START_NOT_STICKY
        }
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        Log.i(TAG, "Data-sync timeout")
        stopSelf()
    }

    override fun onDestroy() {
        if (observingNetwork) {
            connectivity.unregisterNetworkCallback(connectivityCallback)
            observingNetwork = false
        }
        if (active === this) active = null
        worker?.setMethodCallHandler(null)
        worker = null
        engine?.destroy()
        engine = null
        files.shutdownNow()
        super.onDestroy()
    }

    private fun notification(title: String? = null, content: String? = null) =
        NotificationCompat.Builder(this, CHANNEL)
            .setContentTitle(title ?: "Zangetsu")
            .setContentText(content ?: "Preparing downloads…")
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .apply {
                packageManager.getLaunchIntentForPackage(packageName)?.let { intent ->
                    setContentIntent(PendingIntent.getActivity(
                        this@HlsDownloadService, 0, intent,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                    ))
                }
            }
            .build()

    companion object {
        private const val TAG = "download.android"
        private const val CHANNEL = "zangetsu_downloads"
        private const val NOTIFICATION_ID = 4202
        private const val WORKER = "zangetsu/hls_worker"
        private var active: HlsDownloadService? = null
        private var ui: MethodChannel? = null

        fun attach(context: Context, messenger: BinaryMessenger): MethodChannel {
            val app = context.applicationContext
            return MethodChannel(messenger, "zangetsu/hls_service").apply {
                ui = this
                setMethodCallHandler { call, result ->
                    when (call.method) {
                        "running" -> result.success(active != null)
                        "start" -> try {
                            ContextCompat.startForegroundService(app, Intent(app, HlsDownloadService::class.java))
                            result.success(true)
                        } catch (e: Exception) {
                            Log.w(TAG, "Could not request service startup (${e.javaClass.simpleName})")
                            result.success(false)
                        }
                        "command" -> {
                            active?.worker?.invokeMethod("command", call.arguments)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                }
            }
        }

        fun detach(channel: MethodChannel?) {
            channel?.setMethodCallHandler(null)
            if (ui === channel) ui = null
        }

        private fun copyMedia(input: File, output: OutputStream) {
            input.inputStream().use { source ->
                val buffer = ByteArray(256 * 1024)
                while (true) {
                    if (Thread.currentThread().isInterrupted) throw InterruptedIOException()
                    val count = source.read(buffer)
                    if (count < 0) break
                    output.write(buffer, 0, count)
                }
            }
        }

        private fun publishPublic(context: Context, path: String, directory: String): String? {
            val input = File(path)
            if (Build.VERSION.SDK_INT < 29) {
                return try {
                    val folder = File(
                        Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
                        directory,
                    )
                    folder.mkdirs()
                    val target = File(folder, input.name)
                    if (target.exists()) return null
                    val staging = File.createTempFile("zangetsu-", ".part", folder)
                    try {
                        staging.outputStream().use { copyMedia(input, it) }
                        if (staging.renameTo(target)) target.path else null
                    } finally {
                        staging.delete()
                    }
                } catch (_: Exception) {
                    null
                }
            }
            val resolver = context.contentResolver
            val receipt = AtomicFile(File("$path.mediastore"))
            val savedUri = try {
                android.net.Uri.parse(receipt.readFully().toString(Charsets.UTF_8))
            } catch (_: Exception) {
                null
            }
            if (savedUri != null) {
                val pending = try {
                    resolver.query(savedUri, arrayOf(MediaStore.Downloads.IS_PENDING), null, null, null)
                        ?.use { if (it.moveToFirst()) it.getInt(0) else null }
                } catch (_: Exception) {
                    null
                }
                if (pending == 0) return publishedPath(context, savedUri)
                if (pending == 1) {
                    try { resolver.delete(savedUri, null, null) } catch (_: Exception) {}
                }
                receipt.delete()
            }
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, input.name)
                put(MediaStore.Downloads.MIME_TYPE, if (input.extension == "mp4") "video/mp4" else "video/mp2t")
                put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/$directory/")
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            var row: android.net.Uri? = null
            var published = false
            try {
                val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values) ?: return null
                row = uri
                val stream = resolver.openOutputStream(uri) ?: return null
                stream.use { copyMedia(input, it) }
                // Save the identity before the file becomes public. Recovery
                // can adopt an already promoted row without inserting another.
                val state = receipt.startWrite()
                try {
                    state.write(uri.toString().toByteArray(Charsets.UTF_8))
                    receipt.finishWrite(state)
                } catch (e: Exception) {
                    receipt.failWrite(state)
                    throw e
                }
                values.clear()
                values.put(MediaStore.Downloads.IS_PENDING, 0)
                published = resolver.update(uri, values, null, null) == 1
                return if (published) publishedPath(context, uri) else null
            } catch (e: Exception) {
                Log.w(TAG, "Public storage publication failed (${e.javaClass.simpleName})")
                return null
            } finally {
                if (!published) row?.let {
                    try { resolver.delete(it, null, null) } catch (_: Exception) {}
                }
            }
        }

        private fun publishedPath(context: Context, uri: android.net.Uri): String {
            val path = try {
                context.contentResolver.query(uri, arrayOf(MediaStore.MediaColumns.DATA), null, null, null)?.use {
                    if (it.moveToFirst()) it.getString(0) else null
                }
            } catch (_: Exception) {
                null
            }
            return path ?: uri.toString()
        }

        private fun publishToTree(context: Context, path: String, treeUri: String): String? {
            val input = java.io.File(path)
            var document: androidx.documentfile.provider.DocumentFile? = null
            try {
                val tree = androidx.documentfile.provider.DocumentFile.fromTreeUri(
                    context, android.net.Uri.parse(treeUri),
                ) ?: return null
                val pending = tree.createFile("application/octet-stream", "${input.name}.part")
                    ?: return null
                document = pending
                val stream = context.contentResolver.openOutputStream(pending.uri) ?: return null
                stream.use { copyMedia(input, it) }
                if (!pending.renameTo(input.name)) return null
                document = null
                return pending.uri.toString()
            } catch (e: Exception) {
                Log.w(TAG, "SAF publication failed (${e.javaClass.simpleName})")
                return null
            } finally {
                try { document?.delete() } catch (_: Exception) {}
            }
        }
    }
}
