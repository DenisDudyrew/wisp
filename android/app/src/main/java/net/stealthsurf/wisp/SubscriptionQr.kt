package net.stealthsurf.wisp

import android.content.ContentResolver
import android.graphics.BitmapFactory
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.FileProvider
import com.google.zxing.*
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import kotlinx.coroutines.*
import java.io.File

internal fun readQr(width: Int, height: Int, pixels: IntArray): String {
    val source = RGBLuminanceSource(width, height, pixels)
    val hints = mapOf(DecodeHintType.TRY_HARDER to true)
    for (image in listOf(source, source.invert())) {
        try {
            return QRCodeReader().decode(BinaryBitmap(HybridBinarizer(image)), hints).text.trim()
        } catch (_: ReaderException) { /* Try inverted contrast. */ }
    }
    error("QR")
}

private fun decode(resolver: ContentResolver, uri: Uri): String {
    require(uri.scheme == ContentResolver.SCHEME_CONTENT)
    val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
    require(options.outWidth > 0 && options.outHeight > 0)
    while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize.coerceAtLeast(1) > 2048) {
        options.inSampleSize = options.inSampleSize.coerceAtLeast(1) * 2
    }
    options.inJustDecodeBounds = false
    val bitmap = requireNotNull(resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) })
    try {
        val w = bitmap.width
        val h = bitmap.height
        val pixels = IntArray(w * h)
        bitmap.getPixels(pixels, 0, w, 0, 0, w, h)
        return readQr(w, h, pixels).also { require(it.isNotBlank()) }
    } finally {
        bitmap.recycle()
    }
}

@Composable
internal fun qrActions(result: (String?, String?) -> Unit): Pair<() -> Unit, () -> Unit> {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val file = remember { File(context.cacheDir, "qr/capture.jpg") }
    fun captureUri() = FileProvider.getUriForFile(context, "${context.packageName}.qr", file)
    fun scan(uri: Uri, captured: Boolean) {
        scope.launch {
            try {
                result(withContext(Dispatchers.IO) { decode(context.contentResolver, uri) }, null)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                result(null, "QR-код не распознан. Сними его крупнее и целиком или вставь ссылку.")
            } finally {
                if (captured) file.delete()
            }
        }
    }
    val camera = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) {
        if (it) scan(captureUri(), true) else file.delete()
    }
    val gallery = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) {
        if (it != null) scan(it, false)
    }
    return Pair({
        runCatching {
            file.parentFile?.mkdirs()
            file.delete()
            camera.launch(captureUri())
        }.onFailure { result(null, "Камера недоступна. Выбери изображение из галереи.") }
    }, {
        runCatching { gallery.launch("image/*") }
            .onFailure { result(null, "Не удалось открыть галерею. Вставь ссылку вручную.") }
    })
}
