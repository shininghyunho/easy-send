package dev.easysend.easy_send_app

import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var multicastLock: WifiManager.MulticastLock? = null
    private var shareChannel: MethodChannel? = null
    private val copyExecutor = Executors.newSingleThreadExecutor()

    // 가장 최근에 공유받은 파일들. null = 공유로 열린 적 없음.
    private var sharedUris: List<Uri>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        val fromHistory = intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        // 화면 복원·최근 앱 목록으로 열리면 이미 처리한 공유 intent가 다시 전달되므로 무시한다
        if (savedInstanceState == null && !fromHistory) sharedUris = sharedUrisOf(intent)
        copyExecutor.execute { sharedDir().deleteRecursively() }
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        sharedUris = sharedUrisOf(intent) ?: return
        shareChannel?.invokeMethod("sharedFilesArrived", null)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "easy_send/native")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "acquireMulticastLock" -> {
                        acquireMulticastLock()
                        result.success(null)
                    }
                    "saveToDownloads" -> {
                        try {
                            result.success(saveToDownloads(call.argument<String>("path")!!))
                        } catch (e: Exception) {
                            result.error("save_failed", e.message, null)
                        }
                    }
                    "installApk" -> {
                        try {
                            openInstaller(File(call.argument<String>("path")!!))
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("install_failed", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "easy_send/share")
            .apply {
                setMethodCallHandler { call, result ->
                    when (call.method) {
                        "getSharedFiles" -> getSharedFiles(result)
                        else -> result.notImplemented()
                    }
                }
            }
    }

    private fun sharedDir() = File(cacheDir, "shared")

    @Suppress("DEPRECATION") // 타입을 받는 getParcelableExtra는 API 33부터
    private fun sharedUrisOf(intent: Intent): List<Uri>? {
        val uris = when (intent.action) {
            Intent.ACTION_SEND -> listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
            Intent.ACTION_SEND_MULTIPLE ->
                intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
            else -> return null
        }
        // file://은 다른 앱이 이 앱의 내부 파일(개인키 등)을 가리킬 수 있어 받지 않는다
        return uris.filter { it.scheme == "content" }
    }

    // Rust 송신은 파일 경로가 필요한데 공유는 content:// URI로 오므로 캐시에 복사한다.
    private fun getSharedFiles(result: MethodChannel.Result) {
        val uris = sharedUris ?: return result.success(emptyList<String>())
        if (uris.isEmpty()) {
            return result.error("no_files", "파일만 보낼 수 있습니다 (텍스트·링크 제외)", null)
        }
        copyExecutor.execute {
            try {
                val dir = File(sharedDir(), System.nanoTime().toString())
                val paths = uris.mapIndexed { i, uri -> copyToCache(uri, File(dir, "$i")) }
                runOnUiThread { result.success(paths) }
            } catch (e: Exception) {
                runOnUiThread {
                    result.error("copy_failed", "공유한 파일을 읽을 수 없습니다", e.message)
                }
            }
        }
    }

    // 이름이 같은 파일끼리 덮어쓰지 않도록 파일마다 다른 dir을 받는다.
    private fun copyToCache(uri: Uri, dir: File): String {
        val displayName = contentResolver
            .query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null }
        // 다른 앱이 준 이름이므로 경로 부분은 버린다
        val dest = File(dir, File(displayName ?: uri.lastPathSegment ?: "file").name)
        dir.mkdirs()
        contentResolver.openInputStream(uri)!!.use { input ->
            dest.outputStream().use { input.copyTo(it) }
        }
        return dest.path
    }

    // S2: Android는 배터리 절약으로 멀티캐스트 패킷을 기본으로 버림 → lock 필요
    private fun acquireMulticastLock() {
        if (multicastLock?.isHeld == true) return
        val wifi = applicationContext.getSystemService(WIFI_SERVICE) as WifiManager
        multicastLock = wifi.createMulticastLock("easy-send").apply {
            setReferenceCounted(false)
            acquire()
        }
    }

    // S3: scoped storage 때문에 Downloads 직접 쓰기 불가 → MediaStore로 이동.
    // 반환값 = Downloads에 실제로 기록된 표시 이름(충돌 시 MediaStore가 바꿈).
    private fun saveToDownloads(path: String): String {
        val src = File(path)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, src.name)
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
            }
            val resolver = applicationContext.contentResolver
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("MediaStore insert 실패")
            resolver.openOutputStream(uri)!!.use { out ->
                src.inputStream().use { it.copyTo(out) }
            }
            src.delete()
            resolver.query(uri, arrayOf(MediaStore.Downloads.DISPLAY_NAME), null, null, null)
                ?.use { if (it.moveToFirst()) return it.getString(0) }
            return src.name
        }
        val dir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        val dest = File(dir, src.name)
        src.copyTo(dest, overwrite = false)
        src.delete()
        return dest.name
    }

    // 설치 여부는 사용자가 시스템 화면에서 정한다. 서명 키가 지금 앱과 다르면 Android가 거부한다.
    private fun openInstaller(apk: File) {
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", apk)
        startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        )
    }

    override fun onDestroy() {
        multicastLock?.release()
        multicastLock = null
        copyExecutor.shutdown()
        super.onDestroy()
    }
}
