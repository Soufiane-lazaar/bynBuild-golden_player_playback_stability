package com.goldenplayer.golden_player

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RecoverableSecurityException
import android.content.ContentUris
import android.content.Context
import android.content.ContentValues
import android.content.Intent
import android.content.IntentSender
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.hardware.display.DisplayManager
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.net.Uri
import android.database.Cursor
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.provider.MediaStore
import android.provider.Settings
import android.util.Rational
import android.util.Size
import android.view.Display
import android.view.WindowManager
import android.view.LayoutInflater
import android.view.View
import android.widget.Button
import android.widget.ImageView
import android.widget.TextView
import com.ryanheise.audioservice.AudioServiceActivity
import com.google.android.gms.ads.nativead.NativeAd
import com.google.android.gms.ads.nativead.NativeAdView
import io.flutter.plugins.googlemobileads.GoogleMobileAdsPlugin
import io.flutter.plugins.googlemobileads.GoogleMobileAdsPlugin.NativeAdFactory
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

/**
 * Native bridge for GOLDEN PLAYER: MediaStore queries, thumbnails, codec / display / audio-route
 * capability detection, scoped-storage safe rename/delete/publish, PiP, brightness, volume, notifications.
 */
class MainActivity : AudioServiceActivity() {
    private val channelName = "golden/native"
    private val reqMedia = 7421
    private val io = Executors.newFixedThreadPool(3)
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var pendingResult: MethodChannel.Result? = null
    private var pendingRetry: (() -> Boolean)? = null
    private val reqPick = 7422
    private val reqTree = 7423
    private var pickResult: MethodChannel.Result? = null
    private var pipArmed = false
    private var pipW = 16
    private var pipH = 9
    private var initialIntentData: Map<String, String?>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        initialIntentData = extractIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val data = extractIntent(intent)
        if (data != null) channel?.invokeMethod("openUri", data)
    }

    private fun extractIntent(i: Intent?): Map<String, String?>? {
        if (i == null || i.action != Intent.ACTION_VIEW) return null
        val d = i.data ?: return null
        return mapOf("uri" to d.toString(), "mime" to i.type)
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (pipArmed) enterPip(pipW, pipH)
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        channel?.invokeMethod("pip", isInPictureInPictureMode)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        GoogleMobileAdsPlugin.registerNativeAdFactory(
            flutterEngine, "goldenNative", GoldenNativeAdFactory(this)
        )
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "sdkInt" -> result.success(Build.VERSION.SDK_INT)
                "initialUri" -> { result.success(initialIntentData); initialIntentData = null }
                "queryMedia" -> bg(result) { queryMedia(call.argument<String>("kind") ?: "video") }
                "thumbnail" -> bg(result) {
                    thumbnail(call.argument<String>("uri")!!, (call.argument<Int>("id") ?: 0).toLong(),
                        call.argument<String>("kind") ?: "video", call.argument<Int>("size") ?: 256)
                }
                "frame" -> bg(result) {
                    frame(call.argument<String>("uri")!!, (call.argument<Number>("ms") ?: 0).toLong(), call.argument<Int>("width") ?: 320)
                }
                "probe" -> bg(result) { probe(call.argument<String>("uri")!!, call.argument<String>("kind") ?: "video") }
                "capabilities" -> bg(result) { capabilities() }
                "storageInfo" -> bg(result) { storageInfo() }
                "publish" -> bg(result) {
                    publish(call.argument<String>("path")!!, call.argument<String>("mime") ?: "application/octet-stream",
                        call.argument<String>("name")!!, call.argument<String>("collection") ?: "download",
                        call.argument<String>("dir") ?: "Download")
                }
                "saveImage" -> bg(result) { saveImage(call.argument<ByteArray>("bytes")!!, call.argument<String>("name")!!) }
                "pickMedia" -> pickMedia(result)
                "pickTree" -> pickTree(result)
                "listTree" -> bg(result) { listTree(call.argument<String>("uri")!!) }
                "delete" -> deleteMedia(call.argument<List<String>>("uris") ?: emptyList(), result)
                "rename" -> renameMedia(call.argument<String>("uri")!!, call.argument<String>("name")!!, result)
                "setBrightness" -> { setBrightness((call.argument<Double>("value") ?: -1.0).toFloat()); result.success(true) }
                "getBrightness" -> result.success(getBrightness().toDouble())
                "setVolume" -> { setVolume(call.argument<Double>("value") ?: 0.5); result.success(true) }
                "getVolume" -> result.success(getVolume())
                "keepScreenOn" -> {
                    if (call.argument<Boolean>("on") == true) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    result.success(true)
                }
                "armPip" -> {
                    pipArmed = call.argument<Boolean>("armed") == true
                    pipW = call.argument<Int>("w") ?: 16; pipH = call.argument<Int>("h") ?: 9
                    result.success(true)
                }
                "enterPip" -> result.success(enterPip(call.argument<Int>("w") ?: 16, call.argument<Int>("h") ?: 9))
                "notify" -> {
                    notifyProgress(call.argument<Int>("id") ?: 1, call.argument<String>("title") ?: "",
                        call.argument<String>("text") ?: "", call.argument<Int>("progress") ?: -1,
                        call.argument<Boolean>("ongoing") ?: false)
                    result.success(true)
                }
                "cancelNotification" -> {
                    (getSystemService(NOTIFICATION_SERVICE) as NotificationManager).cancel(call.argument<Int>("id") ?: 1)
                    result.success(true)
                }
                "share" -> {
                    val i = Intent(Intent.ACTION_SEND).apply {
                        type = "text/plain"; putExtra(Intent.EXTRA_TEXT, call.argument<String>("text") ?: "")
                    }
                    startActivity(Intent.createChooser(i, null)); result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        super.cleanUpFlutterEngine(flutterEngine)
        GoogleMobileAdsPlugin.unregisterNativeAdFactory(flutterEngine, "goldenNative")
    }

    // region helpers
    private fun bg(result: MethodChannel.Result, block: () -> Any?) {
        io.execute {
            try {
                val v = block()
                main.post { result.success(v) }
            } catch (e: Throwable) {
                main.post { result.error("native", e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }

    private fun optInt(f: MediaFormat, key: String): Int? = try {
        if (f.containsKey(key)) f.getInteger(key) else null
    } catch (e: Throwable) {
        try { if (f.containsKey(key)) f.getFloat(key).toInt() else null } catch (e2: Throwable) { null }
    }

    private fun isHardwareCodec(info: MediaCodecInfo): Boolean {
        if (Build.VERSION.SDK_INT >= 29) return info.isHardwareAccelerated
        val n = info.name.lowercase()
        return !(n.startsWith("omx.google.") || n.startsWith("c2.android.") || n.contains(".sw."))
    }
    // endregion

    // region MediaStore
    private fun queryMedia(kind: String): List<Map<String, Any?>> {
        val video = kind == "video"
        val base = if (video) MediaStore.Video.Media.EXTERNAL_CONTENT_URI else MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        val proj = ArrayList<String>().apply {
            add(MediaStore.MediaColumns._ID); add(MediaStore.MediaColumns.DISPLAY_NAME); add(MediaStore.MediaColumns.TITLE)
            add(MediaStore.MediaColumns.DURATION); add(MediaStore.MediaColumns.SIZE); add(MediaStore.MediaColumns.DATE_ADDED)
            add(MediaStore.MediaColumns.MIME_TYPE); add(MediaStore.MediaColumns.DATA)
            if (video) { add(MediaStore.MediaColumns.WIDTH); add(MediaStore.MediaColumns.HEIGHT) }
            else {
                add(MediaStore.Audio.Media.ARTIST); add(MediaStore.Audio.Media.ALBUM); add(MediaStore.Audio.Media.ALBUM_ID)
                if (Build.VERSION.SDK_INT >= 30) add(MediaStore.Audio.Media.GENRE)
            }
        }
        val selection = if (video) null else "${MediaStore.Audio.Media.IS_MUSIC} != 0 OR ${MediaStore.MediaColumns.DURATION} > 60000"
        val out = ArrayList<Map<String, Any?>>()
        contentResolver.query(base, proj.toTypedArray(), selection, null, "${MediaStore.MediaColumns.DATE_ADDED} DESC")?.use { c ->
            val idx = proj.map { c.getColumnIndex(it) }
            while (c.moveToNext()) {
                val m = HashMap<String, Any?>()
                val id = c.getLong(idx[0])
                m["id"] = id
                m["uri"] = ContentUris.withAppendedId(base, id).toString()
                m["name"] = c.getString(idx[1])
                m["title"] = c.getString(idx[2])
                m["duration"] = c.getLong(idx[3])
                m["size"] = c.getLong(idx[4])
                m["added"] = c.getLong(idx[5])
                m["mime"] = c.getString(idx[6])
                val data = c.getString(idx[7])
                m["path"] = data
                m["folder"] = data?.let { File(it).parent }
                var k = 8
                if (video) { m["width"] = c.getInt(idx[k++]); m["height"] = c.getInt(idx[k++]) }
                else {
                    m["artist"] = c.getString(idx[k++]); m["album"] = c.getString(idx[k++]); m["albumId"] = c.getLong(idx[k++])
                    if (Build.VERSION.SDK_INT >= 30) m["genre"] = c.getString(idx[k])
                }
                out.add(m)
            }
        }
        return out
    }

    private fun bytes(bmp: Bitmap, q: Int = 82): ByteArray {
        val bos = ByteArrayOutputStream()
        bmp.compress(Bitmap.CompressFormat.JPEG, q, bos)
        return bos.toByteArray()
    }

    @Suppress("DEPRECATION")
    private fun thumbnail(uri: String, id: Long, kind: String, size: Int): ByteArray? {
        return try {
            if (Build.VERSION.SDK_INT >= 29) {
                bytes(contentResolver.loadThumbnail(Uri.parse(uri), Size(size, size), null))
            } else if (kind == "video") {
                val b = MediaStore.Video.Thumbnails.getThumbnail(contentResolver, id, MediaStore.Video.Thumbnails.MINI_KIND, null)
                if (b != null) bytes(b) else null
            } else null
        } catch (e: Throwable) { null }
    }

    private fun frame(uri: String, ms: Long, width: Int): ByteArray? {
        val r = MediaMetadataRetriever()
        return try {
            r.setDataSource(this, Uri.parse(uri))
            val b = r.getFrameAtTime(ms * 1000, MediaMetadataRetriever.OPTION_CLOSEST_SYNC) ?: return null
            val scaled = if (width > 0 && b.width > width) Bitmap.createScaledBitmap(b, width, (b.height * (width.toFloat() / b.width)).toInt(), true) else b
            bytes(scaled, if (width > 0) 70 else 95)
        } catch (e: Throwable) { null } finally { try { r.release() } catch (_: Throwable) {} }
    }

    private fun storageInfo(): Map<String, Long> {
        val st = StatFs(Environment.getExternalStorageDirectory().path)
        return mapOf("total" to st.totalBytes, "free" to st.availableBytes)
    }
    // endregion

    // region probing and capabilities
    private fun probe(uri: String, kind: String): Map<String, Any?> {
        val out = HashMap<String, Any?>()
        val u = Uri.parse(uri)
        val retr = MediaMetadataRetriever()
        try {
            retr.setDataSource(this, u)
            out["container"] = retr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_MIMETYPE)
            out["bitrate"] = retr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_BITRATE)?.toLongOrNull()
            out["duration"] = retr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
            if (Build.VERSION.SDK_INT >= 23) out["captureFps"] = retr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_CAPTURE_FRAMERATE)?.toDoubleOrNull()
            out["rotation"] = retr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull()
        } catch (e: Throwable) { out["retrieverError"] = e.message } finally { try { retr.release() } catch (_: Throwable) {} }

        val tracks = ArrayList<Map<String, Any?>>()
        val ex = MediaExtractor()
        try {
            ex.setDataSource(this, u, null)
            val list = MediaCodecList(MediaCodecList.REGULAR_CODECS)
            for (i in 0 until ex.trackCount) {
                val f = ex.getTrackFormat(i)
                val mime = f.getString(MediaFormat.KEY_MIME) ?: continue
                val t = HashMap<String, Any?>()
                t["index"] = i; t["mime"] = mime
                t["language"] = if (f.containsKey(MediaFormat.KEY_LANGUAGE)) f.getString(MediaFormat.KEY_LANGUAGE) else null
                t["bitrate"] = optInt(f, MediaFormat.KEY_BIT_RATE)
                t["profile"] = optInt(f, "profile")
                t["level"] = optInt(f, "level")
                if (mime.startsWith("video/")) {
                    val w = optInt(f, MediaFormat.KEY_WIDTH) ?: 0
                    val h = optInt(f, MediaFormat.KEY_HEIGHT) ?: 0
                    t["width"] = w; t["height"] = h
                    t["fps"] = optInt(f, MediaFormat.KEY_FRAME_RATE)
                    if (Build.VERSION.SDK_INT >= 24) {
                        t["colorTransfer"] = optInt(f, MediaFormat.KEY_COLOR_TRANSFER)
                        t["colorStandard"] = optInt(f, MediaFormat.KEY_COLOR_STANDARD)
                    }
                    if (w > 0 && h > 0) {
                        try {
                            val name = list.findDecoderForFormat(MediaFormat.createVideoFormat(mime, w, h))
                            t["decoder"] = name
                            if (name != null) t["decoderHw"] = decoderHw(name)
                        } catch (_: Throwable) {}
                    }
                } else if (mime.startsWith("audio/")) {
                    val sr = optInt(f, MediaFormat.KEY_SAMPLE_RATE) ?: 0
                    val ch = optInt(f, MediaFormat.KEY_CHANNEL_COUNT) ?: 0
                    t["sampleRate"] = sr; t["channels"] = ch
                    if (Build.VERSION.SDK_INT >= 24) t["pcmEncoding"] = optInt(f, "pcm-encoding")
                    if (sr > 0 && ch > 0) {
                        try {
                            val name = list.findDecoderForFormat(MediaFormat.createAudioFormat(mime, sr, ch))
                            t["decoder"] = name
                            if (name != null) t["decoderHw"] = decoderHw(name)
                        } catch (_: Throwable) {}
                    }
                }
                tracks.add(t)
            }
        } catch (e: Throwable) { out["extractorError"] = e.message } finally { try { ex.release() } catch (_: Throwable) {} }
        out["tracks"] = tracks

        if (kind == "audio") {
            try {
                contentResolver.openInputStream(u)?.use { s ->
                    val b = ByteArray(64); val n = s.read(b)
                    if (n >= 36) {
                        fun u8(i: Int) = b[i].toInt() and 0xFF
                        if (String(b, 0, 4) == "fLaC") {
                            out["sampleRateHeader"] = (u8(18) shl 12) or (u8(19) shl 4) or (u8(20) shr 4)
                            out["channelsHeader"] = ((u8(20) shr 1) and 7) + 1
                            out["bitDepth"] = (((u8(20) and 1) shl 4) or (u8(21) shr 4)) + 1
                            out["headerFormat"] = "FLAC"
                        } else if (String(b, 0, 4) == "RIFF" && String(b, 8, 4) == "WAVE" && String(b, 12, 4) == "fmt ") {
                            out["channelsHeader"] = u8(22) or (u8(23) shl 8)
                            out["sampleRateHeader"] = u8(24) or (u8(25) shl 8) or (u8(26) shl 16) or (u8(27) shl 24)
                            out["bitDepth"] = u8(34) or (u8(35) shl 8)
                            out["headerFormat"] = "WAV"
                        }
                    }
                }
            } catch (_: Throwable) {}
        }
        return out
    }

    private fun decoderHw(name: String): Boolean {
        val info = MediaCodecList(MediaCodecList.ALL_CODECS).codecInfos.firstOrNull { it.name == name } ?: return false
        return isHardwareCodec(info)
    }

    @Suppress("DEPRECATION")
    private fun capabilities(): Map<String, Any?> {
        val out = HashMap<String, Any?>()
        out["sdk"] = Build.VERSION.SDK_INT
        out["device"] = "${Build.MANUFACTURER} ${Build.MODEL}"
        val interesting = listOf(
            "video/avc", "video/hevc", "video/av01", "video/x-vnd.on2.vp9", "video/x-vnd.on2.vp8", "video/mpeg2",
            "video/dolby-vision", "audio/ac3", "audio/eac3", "audio/eac3-joc", "audio/ac4", "audio/flac", "audio/opus",
            "audio/vorbis", "audio/alac", "audio/mpeg", "audio/mp4a-latm"
        )
        val decoders = ArrayList<Map<String, Any?>>()
        val dvProfiles = HashSet<Int>()
        var hevcHdr10 = false; var hevcHdr10Plus = false; var vp9Hdr = false; var av1Hdr = false
        for (info in MediaCodecList(MediaCodecList.ALL_CODECS).codecInfos) {
            if (info.isEncoder) continue
            for (t in info.supportedTypes) {
                if (t.lowercase() !in interesting) continue
                val hw = isHardwareCodec(info)
                decoders.add(mapOf("name" to info.name, "mime" to t.lowercase(), "hw" to hw))
                try {
                    val caps = info.getCapabilitiesForType(t)
                    for (pl in caps.profileLevels) {
                        when (t.lowercase()) {
                            "video/dolby-vision" -> dvProfiles.add(pl.profile)
                            "video/hevc" -> {
                                if (pl.profile == MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10HDR10) hevcHdr10 = true
                                if (pl.profile == MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10HDR10Plus) hevcHdr10Plus = true
                            }
                            "video/x-vnd.on2.vp9" -> if (pl.profile == MediaCodecInfo.CodecProfileLevel.VP9Profile2HDR ||
                                pl.profile == MediaCodecInfo.CodecProfileLevel.VP9Profile2HDR10Plus) vp9Hdr = true
                            "video/av01" -> if (pl.profile == MediaCodecInfo.CodecProfileLevel.AV1ProfileMain10HDR10 ||
                                pl.profile == MediaCodecInfo.CodecProfileLevel.AV1ProfileMain10HDR10Plus) av1Hdr = true
                        }
                    }
                } catch (_: Throwable) {}
            }
        }
        out["decoders"] = decoders
        out["dolbyVisionProfiles"] = dvProfiles.toList()
        out["hevcHdr10"] = hevcHdr10; out["hevcHdr10Plus"] = hevcHdr10Plus; out["vp9Hdr"] = vp9Hdr; out["av1Hdr"] = av1Hdr

        // Display HDR capabilities
        try {
            val dm = getSystemService(DISPLAY_SERVICE) as DisplayManager
            val d = dm.getDisplay(Display.DEFAULT_DISPLAY)
            val types = d.hdrCapabilities?.supportedHdrTypes?.toList() ?: emptyList()
            out["displayHdrTypes"] = types
            if (Build.VERSION.SDK_INT >= 26) out["wideGamut"] = d.isWideColorGamut
        } catch (e: Throwable) { out["displayHdrTypes"] = emptyList<Int>() }

        // Audio outputs
        val am = getSystemService(AUDIO_SERVICE) as AudioManager
        val outs = ArrayList<Map<String, Any?>>()
        for (dev in am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)) {
            outs.add(mapOf(
                "type" to deviceType(dev.type), "name" to (dev.productName?.toString() ?: ""),
                "encodings" to dev.encodings.toList(), "channelCounts" to dev.channelCounts.toList(),
                "sampleRates" to dev.sampleRates.toList()
            ))
        }
        out["outputs"] = outs
        out["activeRoute"] = activeRoute(am)

        // Direct playback (passthrough) support - API 29+
        val pass = HashMap<String, Boolean>()
        if (Build.VERSION.SDK_INT >= 29) {
            val attrs = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build()
            val encs = mapOf("ac3" to 5, "eac3" to 6, "eac3joc" to 18, "ac4" to 17, "truehd" to 14, "dts" to 7, "dtshd" to 8)
            for ((k, enc) in encs) {
                pass[k] = try {
                    val fmt = AudioFormat.Builder().setEncoding(enc).setSampleRate(48000).setChannelMask(AudioFormat.CHANNEL_OUT_5POINT1).build()
                    AudioTrack.isDirectPlaybackSupported(fmt, attrs)
                } catch (_: Throwable) { false }
            }
        }
        out["passthrough"] = pass
        return out
    }

    private fun activeRoute(am: AudioManager): String {
        val devs = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
        val prio = listOf(
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_HDMI, AudioDeviceInfo.TYPE_USB_HEADSET,
            AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_WIRED_HEADSET
        )
        for (p in prio) devs.firstOrNull { it.type == p }?.let { return deviceType(it.type) }
        return "Built-in speaker"
    }

    private fun deviceType(t: Int): String = when (t) {
        AudioDeviceInfo.TYPE_BUILTIN_SPEAKER -> "Built-in speaker"
        AudioDeviceInfo.TYPE_BUILTIN_EARPIECE -> "Earpiece"
        AudioDeviceInfo.TYPE_WIRED_HEADPHONES -> "Wired headphones"
        AudioDeviceInfo.TYPE_WIRED_HEADSET -> "Wired headset"
        AudioDeviceInfo.TYPE_BLUETOOTH_A2DP -> "Bluetooth A2DP"
        AudioDeviceInfo.TYPE_BLUETOOTH_SCO -> "Bluetooth SCO"
        AudioDeviceInfo.TYPE_HDMI -> "HDMI"
        AudioDeviceInfo.TYPE_USB_DEVICE -> "USB device"
        AudioDeviceInfo.TYPE_USB_HEADSET -> "USB headset"
        else -> "Other ($t)"
    }
    // endregion

    // region Storage Access Framework
    private fun pickMedia(result: MethodChannel.Result) {
        val i = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("video/*", "audio/*"))
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        }
        pickResult = result
        try { startActivityForResult(i, reqPick) } catch (e: Throwable) { pickResult = null; result.success(null) }
    }

    private fun pickTree(result: MethodChannel.Result) {
        val i = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        }
        pickResult = result
        try { startActivityForResult(i, reqTree) } catch (e: Throwable) { pickResult = null; result.success(null) }
    }

    private fun listTree(treeUri: String): List<Map<String, Any?>> {
        val tree = Uri.parse(treeUri)
        val out = ArrayList<Map<String, Any?>>()
        walkTree(tree, DocumentsContract.getTreeDocumentId(tree), "", 0, out)
        return out
    }

    private fun walkTree(tree: Uri, docId: String, folder: String, depth: Int, out: ArrayList<Map<String, Any?>>) {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, docId)
        val cols = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE, DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED
        )
        contentResolver.query(children, cols, null, null, null)?.use { c ->
            while (c.moveToNext()) {
                val id = c.getString(0); val name = c.getString(1) ?: ""; val mime = c.getString(2) ?: ""
                if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                    if (depth < 4) walkTree(tree, id, name, depth + 1, out)
                } else if (mime.startsWith("video/") || mime.startsWith("audio/")) {
                    out.add(mapOf(
                        "uri" to DocumentsContract.buildDocumentUriUsingTree(tree, id).toString(),
                        "name" to name, "mime" to mime, "size" to (if (c.isNull(3)) 0L else c.getLong(3)),
                        "added" to (if (c.isNull(4)) 0L else c.getLong(4) / 1000), "folder" to folder
                    ))
                }
            }
        }
    }
    // endregion

    // region scoped-storage operations
    private fun launchSender(sender: IntentSender, result: MethodChannel.Result, retry: () -> Boolean) {
        pendingResult = result; pendingRetry = retry
        try {
            startIntentSenderForResult(sender, reqMedia, null, 0, 0, 0)
        } catch (e: Throwable) {
            pendingResult = null; pendingRetry = null
            result.success(false)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == reqPick || requestCode == reqTree) {
            val r = pickResult
            pickResult = null
            if (r == null) return
            if (resultCode != RESULT_OK || data == null) { r.success(null); return }
            if (requestCode == reqTree) {
                val u = data.data
                if (u == null) { r.success(null); return }
                try { contentResolver.takePersistableUriPermission(u, Intent.FLAG_GRANT_READ_URI_PERMISSION) } catch (_: Throwable) {}
                r.success(u.toString())
                return
            }
            val uris = ArrayList<Uri>()
            data.clipData?.let { cd -> for (i in 0 until cd.itemCount) uris.add(cd.getItemAt(i).uri) }
            if (uris.isEmpty()) data.data?.let { uris.add(it) }
            val out = ArrayList<Map<String, Any?>>()
            for (u in uris) {
                try { contentResolver.takePersistableUriPermission(u, Intent.FLAG_GRANT_READ_URI_PERMISSION) } catch (_: Throwable) {}
                var name: String? = null; var size = 0L
                contentResolver.query(u, null, null, null, null)?.use { c: Cursor ->
                    if (c.moveToFirst()) {
                        val ni = c.getColumnIndex(OpenableColumns.DISPLAY_NAME); val si = c.getColumnIndex(OpenableColumns.SIZE)
                        if (ni >= 0) name = c.getString(ni)
                        if (si >= 0 && !c.isNull(si)) size = c.getLong(si)
                    }
                }
                out.add(mapOf("uri" to u.toString(), "name" to (name ?: u.lastPathSegment), "size" to size, "mime" to contentResolver.getType(u)))
            }
            r.success(out)
            return
        }
        if (requestCode == reqMedia) {
            val r = pendingResult; val retry = pendingRetry
            pendingResult = null; pendingRetry = null
            if (r != null) {
                if (resultCode == RESULT_OK) io.execute {
                    val ok = try { retry?.invoke() ?: true } catch (e: Throwable) { false }
                    main.post { r.success(ok) }
                } else r.success(false)
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun deleteMedia(uris: List<String>, result: MethodChannel.Result) {
        if (uris.isEmpty()) { result.success(true); return }
        val list = uris.map { Uri.parse(it) }
        if (Build.VERSION.SDK_INT >= 30) {
            val pi = MediaStore.createDeleteRequest(contentResolver, list)
            launchSender(pi.intentSender, result) { true }
            return
        }
        io.execute {
            try {
                for (u in list) contentResolver.delete(u, null, null)
                main.post { result.success(true) }
            } catch (e: RecoverableSecurityException) {
                main.post { launchSender(e.userAction.actionIntent.intentSender, result) {
                    list.forEach { contentResolver.delete(it, null, null) }; true } }
            } catch (e: Throwable) { main.post { result.success(false) } }
        }
    }

    private fun renameMedia(uri: String, name: String, result: MethodChannel.Result) {
        val u = Uri.parse(uri)
        val doRename = {
            val v = ContentValues().apply { put(MediaStore.MediaColumns.DISPLAY_NAME, name) }
            contentResolver.update(u, v, null, null) > 0
        }
        io.execute {
            try {
                val ok = doRename()
                main.post { result.success(ok) }
            } catch (e: Throwable) {
                main.post {
                    if (Build.VERSION.SDK_INT >= 30) {
                        launchSender(MediaStore.createWriteRequest(contentResolver, listOf(u)).intentSender, result) { doRename() }
                    } else if (Build.VERSION.SDK_INT >= 29 && e is RecoverableSecurityException) {
                        launchSender(e.userAction.actionIntent.intentSender, result) { doRename() }
                    } else result.success(false)
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun publish(path: String, mime: String, name: String, collection: String, dir: String): String? {
        val src = File(path)
        if (!src.exists()) return null
        val rel = "$dir/GOLDEN PLAYER"
        if (Build.VERSION.SDK_INT >= 29) {
            val base = when (collection) {
                "video" -> MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                "audio" -> MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                else -> MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            }
            val v = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(MediaStore.MediaColumns.RELATIVE_PATH, rel)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(base, v) ?: return null
            try {
                contentResolver.openOutputStream(uri)?.use { o -> src.inputStream().use { it.copyTo(o) } }
                val done = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
                contentResolver.update(uri, done, null, null)
                return uri.toString()
            } catch (e: Throwable) {
                contentResolver.delete(uri, null, null)
                throw e
            }
        } else {
            val folder = File(Environment.getExternalStoragePublicDirectory(dir), "GOLDEN PLAYER")
            folder.mkdirs()
            val dst = File(folder, name)
            src.copyTo(dst, true)
            MediaScannerConnection.scanFile(this, arrayOf(dst.absolutePath), arrayOf(mime), null)
            return Uri.fromFile(dst).toString()
        }
    }

    @Suppress("DEPRECATION")
    private fun saveImage(data: ByteArray, name: String): Boolean {
        if (Build.VERSION.SDK_INT >= 29) {
            val v = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, "image/jpeg")
                put(MediaStore.MediaColumns.RELATIVE_PATH, "Pictures/GOLDEN PLAYER")
            }
            val uri = contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, v) ?: return false
            contentResolver.openOutputStream(uri)?.use { it.write(data) }
            return true
        }
        val dir = getExternalFilesDir(Environment.DIRECTORY_PICTURES) ?: return false
        dir.mkdirs()
        File(dir, name).writeBytes(data)
        return true
    }
    // endregion

    // region device controls
    private fun setBrightness(v: Float) {
        val lp = window.attributes
        lp.screenBrightness = if (v < 0) WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE else v.coerceIn(0.01f, 1f)
        window.attributes = lp
    }

    private fun getBrightness(): Float {
        val cur = window.attributes.screenBrightness
        if (cur >= 0) return cur
        return try { Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS) / 255f } catch (e: Throwable) { 0.5f }
    }

    private fun setVolume(v: Double) {
        val am = getSystemService(AUDIO_SERVICE) as AudioManager
        val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        am.setStreamVolume(AudioManager.STREAM_MUSIC, (v.coerceIn(0.0, 1.0) * max).toInt(), 0)
    }

    private fun getVolume(): Double {
        val am = getSystemService(AUDIO_SERVICE) as AudioManager
        val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
        return am.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / max
    }

    private fun enterPip(w: Int, h: Int): Boolean {
        if (Build.VERSION.SDK_INT < 26) return false
        return try {
            var ratio = w.toDouble() / h.coerceAtLeast(1)
            ratio = ratio.coerceIn(0.43, 2.35)
            val p = PictureInPictureParams.Builder().setAspectRatio(Rational((ratio * 1000).toInt(), 1000)).build()
            enterPictureInPictureMode(p)
        } catch (e: Throwable) { false }
    }

    @Suppress("DEPRECATION")
    private fun notifyProgress(id: Int, title: String, text: String, progress: Int, ongoing: Boolean) {
        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        val chId = "golden_downloads"
        val b: android.app.Notification.Builder
        if (Build.VERSION.SDK_INT >= 26) {
            if (nm.getNotificationChannel(chId) == null) {
                nm.createNotificationChannel(NotificationChannel(chId, "Downloads", NotificationManager.IMPORTANCE_LOW))
            }
            b = android.app.Notification.Builder(this, chId)
        } else {
            b = android.app.Notification.Builder(this)
        }
        val launch = packageManager.getLaunchIntentForPackage(packageName)
        val pi = PendingIntent.getActivity(this, 0, launch, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        b.setSmallIcon(R.drawable.ic_stat_golden).setContentTitle(title).setContentText(text)
            .setOngoing(ongoing).setOnlyAlertOnce(true).setContentIntent(pi).setAutoCancel(!ongoing)
        if (progress in 0..100) b.setProgress(100, progress, false) else if (progress == -2) b.setProgress(0, 0, true)
        try { nm.notify(id, b.build()) } catch (_: SecurityException) {}
    }
    // endregion

}


/** Compact native-ad template styled for GOLDEN PLAYER. */
private class GoldenNativeAdFactory(private val context: Context) : NativeAdFactory {
    override fun createNativeAd(nativeAd: NativeAd, customOptions: MutableMap<String, Any>?): NativeAdView {
        val view = LayoutInflater.from(context)
            .inflate(R.layout.golden_native_ad, null) as NativeAdView
        val headline = view.findViewById<TextView>(R.id.ad_headline)
        val body = view.findViewById<TextView>(R.id.ad_body)
        val action = view.findViewById<Button>(R.id.ad_call_to_action)
        val icon = view.findViewById<ImageView>(R.id.ad_icon)

        headline.text = nativeAd.headline
        view.headlineView = headline
        if (nativeAd.body.isNullOrBlank()) {
            body.visibility = View.GONE
        } else {
            body.text = nativeAd.body
            body.visibility = View.VISIBLE
            view.bodyView = body
        }
        if (nativeAd.callToAction.isNullOrBlank()) {
            action.visibility = View.GONE
        } else {
            action.text = nativeAd.callToAction
            action.visibility = View.VISIBLE
            view.callToActionView = action
        }
        val drawable = nativeAd.icon?.drawable
        if (drawable == null) {
            icon.visibility = View.GONE
        } else {
            icon.setImageDrawable(drawable)
            icon.visibility = View.VISIBLE
            view.iconView = icon
        }
        view.setNativeAd(nativeAd)
        return view
    }
}
