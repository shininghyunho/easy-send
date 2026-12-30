package dev.easysend.easy_send_app

import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

private const val PICK_FOLDER_REQUEST = 1001

class MainActivity : FlutterActivity() {
    private var multicastLock: WifiManager.MulticastLock? = null
    private var shareChannel: MethodChannel? = null
    private val copyExecutor = Executors.newSingleThreadExecutor()

    // 폴더 선택 화면이 닫힐 때 답할 곳. null = 열려 있지 않음.
    private var pickFolderResult: MethodChannel.Result? = null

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
                    "startTransferService" -> {
                        try {
                            startService(transferService())
                            result.success(null)
                        } catch (e: IllegalStateException) {
                            // 앱이 이미 화면에 없으면 Android가 시작을 거부할 수 있다
                            result.error("start_failed", e.message, null)
                        }
                    }
                    "stopTransferService" -> {
                        stopService(transferService())
                        result.success(null)
                    }
                    "saveToDownloads" -> {
                        try {
                            result.success(saveToDownloads(call.argument<String>("path")!!))
                        } catch (e: Exception) {
                            result.error("save_failed", e.message, null)
                        }
                    }
                    "pickFolder" -> pickFolder(result)
                    "saveToFolder" -> saveToFolder(
                        File(call.argument<String>("path")!!),
                        Uri.parse(call.argument<String>("uri")!!),
                        result,
                    )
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

    private fun transferService() = Intent(this, TransferService::class.java)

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
        val displayName = displayNameOf(uri)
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

    private fun pickFolder(result: MethodChannel.Result) {
        if (pickFolderResult != null) return result.success(null)
        try {
            @Suppress("DEPRECATION") // FlutterActivity는 registerForActivityResult를 지원하지 않는다
            startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), PICK_FOLDER_REQUEST)
            pickFolderResult = result
        } catch (e: Exception) {
            result.error("pick_failed", e.message, null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != PICK_FOLDER_REQUEST) {
            @Suppress("DEPRECATION")
            return super.onActivityResult(requestCode, resultCode, data)
        }
        val result = pickFolderResult ?: return
        pickFolderResult = null
        val tree = data?.data ?: return result.success(null)
        try {
            // 이 호출이 없으면 앱을 다시 켰을 때 권한이 사라진다
            contentResolver.takePersistableUriPermission(
                tree,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            )
            val name = displayNameOf(folderDocument(tree)) ?: tree.lastPathSegment!!
            result.success(mapOf("uri" to tree.toString(), "name" to name))
        } catch (e: Exception) {
            result.error("pick_failed", e.message, null)
        }
    }

    private fun folderDocument(tree: Uri): Uri =
        DocumentsContract.buildDocumentUriUsingTree(
            tree, DocumentsContract.getTreeDocumentId(tree)
        )

    private fun displayNameOf(document: Uri): String? = contentResolver
        .query(document, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
        ?.use { if (it.moveToFirst()) it.getString(0) else null }

    // 반환값 = 실제로 기록된 이름. 같은 이름이 있으면 시스템이 번호를 붙인다.
    private fun saveToFolder(src: File, tree: Uri, result: MethodChannel.Result) {
        copyExecutor.execute {
            try {
                val name = copyToFolder(src, tree)
                src.delete()
                runOnUiThread { result.success(name) }
            } catch (e: Exception) {
                runOnUiThread { result.error("save_failed", e.message, null) }
            }
        }
    }

    private fun copyToFolder(src: File, tree: Uri): String {
        // 확장자와 맞지 않는 타입을 주면 시스템이 번호를 확장자 뒤에 붙인다
        val type = MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(src.extension.lowercase()) ?: "application/octet-stream"
        val dest = DocumentsContract.createDocument(
            contentResolver, folderDocument(tree), type, src.name
        ) ?: throw IllegalStateException("파일을 만들 수 없음")
        try {
            contentResolver.openOutputStream(dest)!!.use { out ->
                src.inputStream().use { it.copyTo(out) }
            }
            return displayNameOf(dest) ?: src.name
        } catch (e: Exception) {
            // 쓰다 만 파일을 남기지 않는다. 지우지 못해도 원래 오류를 알린다
            runCatching { DocumentsContract.deleteDocument(contentResolver, dest) }
            throw e
        }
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
        // 화면이 없어지면 전송이 끝나도 서비스를 꺼 줄 Dart 코드가 없다
        stopService(transferService())
        multicastLock?.release()
        multicastLock = null
        copyExecutor.shutdown()
        super.onDestroy()
    }
}
