package com.recitequran.app.pad

import android.app.Activity
import android.content.Context
import android.util.Log
import com.google.android.play.core.assetpacks.AssetPackManager
import com.google.android.play.core.assetpacks.AssetPackManagerFactory
import com.google.android.play.core.assetpacks.AssetPackState
import com.google.android.play.core.assetpacks.AssetPackStateUpdateListener
import com.google.android.play.core.assetpacks.model.AssetPackStatus
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList

/**
 * Play Asset Delivery Manager for Quran asset packs.
 * Handles on-demand download and access to asset pack modules.
 */
class PadManager private constructor(context: Context) {

    private val assetPackManager: AssetPackManager =
        AssetPackManagerFactory.getInstance(context.applicationContext)
    private val packPaths = ConcurrentHashMap<String, String>()
    private val activeListeners = CopyOnWriteArrayList<AssetPackStateUpdateListener>()

    companion object {
        private const val TAG = "PadManager"

        @Volatile
        private var INSTANCE: PadManager? = null

        fun getInstance(context: Context): PadManager {
            return INSTANCE ?: synchronized(this) {
                INSTANCE ?: PadManager(context.applicationContext).also { INSTANCE = it }
            }
        }
    }

    /** Asset pack names matching dynamic feature / asset pack module names */
    enum class Pack(val packName: String, val essential: Boolean) {
        FONTS("pack_fonts", true),
        HI("pack_hi", true),
        WI("pack_wi", true),
        HA_AUDIO("pack_ha_audio", false),
        WA_AUDIO("pack_wa_audio", false),
        XLS("pack_xls", true);

        val stringsResId: Int
            get() = when (this) {
                FONTS -> com.recitequran.app.R.string.pad_downloading_fonts
                HI -> com.recitequran.app.R.string.pad_downloading_hi
                WI -> com.recitequran.app.R.string.pad_downloading_wi
                HA_AUDIO -> com.recitequran.app.R.string.pad_downloading_ha_audio
                WA_AUDIO -> com.recitequran.app.R.string.pad_downloading_wa_audio
                XLS -> com.recitequran.app.R.string.pad_downloading_xls
            }

        companion object {
            fun fromPackName(value: String): Pack? {
                return values().firstOrNull {
                    it.packName.equals(value, ignoreCase = true) ||
                        it.name.equals(value, ignoreCase = true)
                }
            }
        }
    }

    /** Progress callback for download */
    data class PadProgress(
        val pack: Pack,
        val status: PadStatus,
        val progress: Float = 0f,
        val bytesDownloaded: Long = 0L,
        val totalBytes: Long = 0L,
        val errorMessage: String? = null,
        val path: String? = null
    )

    enum class PadStatus(val wireName: String) {
        PENDING("pending"),
        DOWNLOADING("downloading"),
        COMPLETED("completed"),
        FAILED("failed"),
        CANCELLED("cancelled"),
        ALREADY_INSTALLED("alreadyInstalled")
    }

    /** Check if a pack is already installed/available */
    fun isPackInstalled(pack: Pack): Boolean {
        return try {
            val assetsPath = assetPackManager.getPackLocation(pack.packName)?.assetsPath()
            assetsPath != null && File(assetsPath).exists()
        } catch (e: Exception) {
            Log.w(TAG, "isPackInstalled(${pack.packName}) failed", e)
            false
        }
    }

    /** Get the local path for an installed pack */
    fun getPackPath(pack: Pack): String? {
        return packPaths[pack.packName] ?: try {
            val assetsPath = assetPackManager.getPackLocation(pack.packName)?.assetsPath()
            if (assetsPath != null) {
                packPaths[pack.packName] = assetsPath
            }
            assetsPath
        } catch (e: Exception) {
            Log.w(TAG, "getPackPath(${pack.packName}) failed", e)
            null
        }
    }

    /** Request download of a pack with progress updates */
    fun requestPack(pack: Pack, onProgress: (PadProgress) -> Unit) {
        if (isPackInstalled(pack)) {
            onProgress(
                PadProgress(
                    pack = pack,
                    status = PadStatus.ALREADY_INSTALLED,
                    progress = 1f,
                    path = getPackPath(pack)
                )
            )
            return
        }

        onProgress(PadProgress(pack = pack, status = PadStatus.PENDING))

        lateinit var listener: AssetPackStateUpdateListener
        listener = AssetPackStateUpdateListener { state: AssetPackState ->
            if (state.name() != pack.packName) return@AssetPackStateUpdateListener

            when (state.status()) {
                AssetPackStatus.PENDING -> {
                    onProgress(PadProgress(pack = pack, status = PadStatus.PENDING))
                }
                AssetPackStatus.DOWNLOADING, AssetPackStatus.TRANSFERRING -> {
                    val total = state.totalBytesToDownload()
                    val downloaded = state.bytesDownloaded()
                    val progress = if (total > 0L) downloaded.toFloat() / total else 0f
                    onProgress(
                        PadProgress(
                            pack = pack,
                            status = PadStatus.DOWNLOADING,
                            progress = progress,
                            bytesDownloaded = downloaded,
                            totalBytes = total
                        )
                    )
                }
                AssetPackStatus.COMPLETED -> {
                    val assetsPath = getPackPath(pack)
                    unregisterListenerSafe(listener)
                    onProgress(
                        PadProgress(
                            pack = pack,
                            status = PadStatus.COMPLETED,
                            progress = 1f,
                            bytesDownloaded = state.totalBytesToDownload(),
                            totalBytes = state.totalBytesToDownload(),
                            path = assetsPath
                        )
                    )
                }
                AssetPackStatus.FAILED -> {
                    unregisterListenerSafe(listener)
                    onProgress(
                        PadProgress(
                            pack = pack,
                            status = PadStatus.FAILED,
                            errorMessage = "AssetPack error code: ${state.errorCode()}"
                        )
                    )
                }
                AssetPackStatus.CANCELED -> {
                    unregisterListenerSafe(listener)
                    onProgress(PadProgress(pack = pack, status = PadStatus.CANCELLED))
                }
                else -> Unit
            }
        }

        activeListeners.add(listener)
        assetPackManager.registerListener(listener)

        assetPackManager.fetch(listOf(pack.packName))
            .addOnFailureListener { e ->
                unregisterListenerSafe(listener)
                onProgress(
                    PadProgress(
                        pack = pack,
                        status = PadStatus.FAILED,
                        errorMessage = e.message ?: "Failed to fetch ${pack.packName}"
                    )
                )
            }
    }

    /** Request multiple packs sequentially */
    fun requestPacks(packs: List<Pack>, onProgress: (PadProgress) -> Unit) {
        if (packs.isEmpty()) return

        fun next(index: Int) {
            if (index >= packs.size) return
            requestPack(packs[index]) { progress ->
                onProgress(progress)
                if (progress.status == PadStatus.COMPLETED ||
                    progress.status == PadStatus.ALREADY_INSTALLED
                ) {
                    next(index + 1)
                }
            }
        }

        next(0)
    }

    private fun unregisterListenerSafe(listener: AssetPackStateUpdateListener) {
        if (activeListeners.remove(listener)) {
            try {
                assetPackManager.unregisterListener(listener)
            } catch (e: Exception) {
                Log.w(TAG, "Failed to unregister listener", e)
            }
        }
    }

    /** Get all essential packs */
    val essentialPacks: List<Pack>
        get() = Pack.values().filter { it.essential }

    /** Get all optional packs */
    val optionalPacks: List<Pack>
        get() = Pack.values().filter { !it.essential }

    /** Cancel all ongoing downloads */
    fun cancelAll() {
        try {
            assetPackManager.cancel(Pack.values().map { it.packName })
        } catch (e: Exception) {
            Log.w(TAG, "cancelAll failed", e)
        }
        val listeners = activeListeners.toList()
        activeListeners.clear()
        listeners.forEach { listener ->
            try {
                assetPackManager.unregisterListener(listener)
            } catch (_: Exception) {
            }
        }
    }

    /** Get list of all installed packs */
    fun getInstalledPacks(): List<Pack> {
        return Pack.values().filter { isPackInstalled(it) }
    }

    /** Get list of missing essential packs */
    fun getMissingEssentialPacks(): List<Pack> {
        return essentialPacks.filter { !isPackInstalled(it) }
    }

    /** Clear cached paths (call after app update) */
    fun clearCache() {
        packPaths.clear()
    }
}

/** Extension for easy access in Activity/Fragment */
fun Activity.getPadManager(): PadManager = PadManager.getInstance(this)

fun Context.getPadManager(): PadManager = PadManager.getInstance(this)
