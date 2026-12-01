// ===== 1) AndroidManifest.xml =====
// Di dalam <manifest> (di luar <application>):
//   <uses-permission android:name="android.permission.CAMERA" />
//   <uses-feature android:name="android.hardware.camera" android:required="false" />
// Di dalam <application>:
//   <provider
//       android:name="androidx.core.content.FileProvider"
//       android:authorities="${applicationId}.fileprovider"
//       android:exported="false"
//       android:grantUriPermissions="true">
//       <meta-data android:name="android.support.FILE_PROVIDER_PATHS"
//                  android:resource="@xml/file_paths" />
//   </provider>
//
// ===== 2) res/xml/file_paths.xml (buat file baru) =====
//   <?xml version="1.0" encoding="utf-8"?>
//   <paths>
//       <external-files-path name="report_photos" path="Pictures/Laporan Kegiatan/" />
//       <files-path name="internal_report_photos" path="Pictures/Laporan Kegiatan/" />
//   </paths>
//
// ===== 3) MainActivity.kt: tambahkan import dan isi berikut =====

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.util.Log
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebView
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatActivity
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import java.io.File
import java.io.IOException

class MainActivity : AppCompatActivity() {

    private lateinit var webView: WebView
    private var filePathCallback: ValueCallback<Array<Uri>>? = null
    private var cameraUri: Uri? = null
    private var cameraPhotoFile: File? = null

    private val cameraPermission =
        registerForActivityResult(ActivityResultContracts.RequestPermission()) { /* hasil tidak perlu ditangani */ }

    private val chooserLauncher =
        registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
            var uris: Array<Uri>? = null
            if (result.resultCode == Activity.RESULT_OK) {
                val data = result.data
                val clip = data?.clipData
                uris = when {
                    clip != null -> Array(clip.itemCount) { clip.getItemAt(it).uri }
                    data?.data != null -> arrayOf(data.data!!)
                    cameraUri != null -> arrayOf(cameraUri!!)
                    else -> null
                }
            } else {
                cameraPhotoFile?.delete()
            }
            if (cameraPhotoFile?.length() == 0L) cameraPhotoFile?.delete()
            filePathCallback?.onReceiveValue(uris)
            filePathCallback = null
            cameraUri = null
            cameraPhotoFile = null
        }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // ... kode Anda yang sudah ada (setContentView, webView = findViewById(...), loadUrl, dst.)

        webView.settings.javaScriptEnabled = true
        webView.settings.domStorageEnabled = true
        webView.settings.allowFileAccess = true

        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            cameraPermission.launch(Manifest.permission.CAMERA)
        }

        webView.webChromeClient = object : WebChromeClient() {
            override fun onShowFileChooser(
                view: WebView,
                callback: ValueCallback<Array<Uri>>,
                params: FileChooserParams
            ): Boolean {
                filePathCallback?.onReceiveValue(null)
                filePathCallback = callback

                // Simpan hasil kamera pada folder khusus aplikasi, tanpa izin penyimpanan umum.
                var cameraIntent: Intent? = null
                if (ContextCompat.checkSelfPermission(this@MainActivity, Manifest.permission.CAMERA)
                    == PackageManager.PERMISSION_GRANTED) {
                    try {
                        val picturesDir = getExternalFilesDir(Environment.DIRECTORY_PICTURES)
                            ?: File(filesDir, Environment.DIRECTORY_PICTURES)
                        val reportPhotoDir = File(picturesDir, "Laporan Kegiatan")
                        if (!reportPhotoDir.isDirectory && !reportPhotoDir.mkdirs()) {
                            throw IOException("Folder foto laporan tidak dapat dibuat")
                        }
                        val photo = File.createTempFile("kegiatan_", ".jpg", reportPhotoDir)
                        cameraPhotoFile = photo
                        cameraUri = FileProvider.getUriForFile(
                            this@MainActivity, "$packageName.fileprovider", photo
                        )
                        cameraIntent = Intent(MediaStore.ACTION_IMAGE_CAPTURE).apply {
                            putExtra(MediaStore.EXTRA_OUTPUT, cameraUri)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                        }
                    } catch (error: Exception) {
                        Log.e("FileChooserSupport", "Folder foto laporan gagal disiapkan", error)
                        cameraPhotoFile?.delete()
                        cameraPhotoFile = null
                        cameraUri = null
                    }
                }

                val intent: Intent = if (params.isCaptureEnabled && cameraIntent != null) {
                    cameraIntent                     // tombol "Ambil Foto": langsung buka kamera
                } else {
                    val picker = params.createIntent() // tombol "Unggah Berkas": pemilih berkas
                    Intent.createChooser(picker, "Pilih berkas").apply {
                        if (cameraIntent != null) putExtra(Intent.EXTRA_INITIAL_INTENTS, arrayOf(cameraIntent))
                    }
                }

                return try {
                    chooserLauncher.launch(intent)
                    true
                } catch (e: Exception) {
                    cameraPhotoFile?.delete()
                    cameraPhotoFile = null
                    cameraUri = null
                    filePathCallback?.onReceiveValue(null)
                    filePathCallback = null
                    false
                }
            }
        }
    }
}
