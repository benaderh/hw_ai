package com.recitequran.app.pad

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import org.json.JSONObject

/**
 * Flutter MethodChannel bridge for Play Asset Delivery.
 * Exposes PAD functionality to Dart code.
 */
class PadMethodChannel : FlutterPlugin, MethodCallHandler, EventChannel.StreamHandler {

    private var context: Context? = null
    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null
    private var eventSink: EventChannel.EventSink? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        methodChannel = MethodChannel(binding.binaryMessenger, "com.recitequran.app/pad")
        methodChannel?.setMethodCallHandler(this)

        eventChannel = EventChannel(binding.binaryMessenger, "com.recitequran.app/pad_progress")
        eventChannel?.setStreamHandler(this)
    }

    /** Convenience method for registration from MainActivity.configureFlutterEngine */
    fun onAttachedToEngine(context: Context, flutterEngine: FlutterEngine) {
        this.context = context.applicationContext
        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.recitequran.app/pad")
        methodChannel?.setMethodCallHandler(this)

        eventChannel = EventChannel(flutterEngine.dartExecutor.binaryMessenger, "com.recitequran.app/pad_progress")
        eventChannel?.setStreamHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        eventChannel?.setStreamHandler(null)
        eventChannel = null
        eventSink = null
        context = null
    }

    override fun onMethodCall(call: MethodCall, result: Result) {
        val padManager = context?.let { PadManager.getInstance(it) } ?: run {
            result.error("UNAVAILABLE", "Context is not attached", null)
            return
        }

        when (call.method) {
            "getInstalledPacks" -> {
                val packs = padManager.getInstalledPacks().map { it.packName }
                result.success(packs)
            }
            "getMissingEssentialPacks" -> {
                val packs = padManager.getMissingEssentialPacks().map { it.packName }
                result.success(packs)
            }
            "isPackInstalled" -> {
                val pack = parsePackArg(call, result) ?: return
                result.success(padManager.isPackInstalled(pack))
            }
            "getPackPath" -> {
                val pack = parsePackArg(call, result) ?: return
                result.success(padManager.getPackPath(pack))
            }
            "requestPack" -> {
                val pack = parsePackArg(call, result) ?: return
                padManager.requestPack(pack) { progress -> sendProgress(progress) }
                result.success(true)
            }
            "requestEssentialPacks" -> {
                padManager.requestPacks(padManager.essentialPacks) { progress -> sendProgress(progress) }
                result.success(true)
            }
            "cancelAll" -> {
                padManager.cancelAll()
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun parsePackArg(call: MethodCall, result: Result): PadManager.Pack? {
        val packName = call.argument<String>("packName")
        if (packName.isNullOrBlank()) {
            result.error("INVALID_ARG", "Missing packName argument", null)
            return null
        }
        val pack = PadManager.Pack.fromPackName(packName)
        if (pack == null) {
            result.error("INVALID_PACK", "Unknown pack: $packName", null)
            return null
        }
        return pack
    }

    private fun sendProgress(progress: PadManager.PadProgress) {
        val json = JSONObject().apply {
            put("pack", progress.pack.packName)
            put("status", progress.status.wireName)
            put("progress", progress.progress.toDouble())
            put("bytesDownloaded", progress.bytesDownloaded)
            put("totalBytes", progress.totalBytes)
            progress.errorMessage?.let { put("errorMessage", it) }
            progress.path?.let { put("path", it) }
        }.toString()

        mainHandler.post {
            eventSink?.success(json)
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }
}
