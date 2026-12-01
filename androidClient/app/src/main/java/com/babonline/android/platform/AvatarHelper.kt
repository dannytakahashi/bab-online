package com.babonline.android.platform

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Rect
import android.media.ExifInterface
import android.net.Uri
import android.util.Base64
import java.io.ByteArrayOutputStream
import kotlin.math.min

/**
 * Stock avatar helpers (1..82), custom `/avatar/...` URL validation,
 * and 200x200 circular-inset (16% padding) PNG encoder with EXIF orientation correction.
 */
object AvatarHelper {
    const val STOCK_AVATAR_COUNT = 82
    private const val UPLOAD_CANVAS_PX = 200
    private const val UPLOAD_INSET_FRAC = 0.16f // 32px margin on each side -> 136px inner circle
    private const val MAX_DATA_URL_CHARS = 682_666

    fun stockAssetUri(pic: Int): String? {
        if (pic !in 1..STOCK_AVATAR_COUNT) return null
        return "file:///android_asset/avatars/profile$pic.webp"
    }

    fun isValidAvatarPath(path: String?): Boolean {
        if (path.isNullOrBlank()) return false
        if (path.length > 512) return false
        if (!path.startsWith("/avatar/")) return false
        if (path.contains("//") || path.any { it.isWhitespace() }) return false
        return true
    }

    fun resolveAvatarUrl(origin: String, avatarUrl: String?): String? {
        if (!isValidAvatarPath(avatarUrl)) return null
        return origin.trimEnd('/') + avatarUrl
    }

    /**
     * Computes a transformation matrix for an EXIF orientation tag.
     * Returns null for NORMAL / UNDEFINED (no transform needed).
     */
    fun exifMatrix(orientation: Int): Matrix? {
        val m = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> m.setScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> m.setRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> {
                m.setRotate(180f)
                m.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                m.setRotate(90f)
                m.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_90 -> m.setRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                m.setRotate(-90f)
                m.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_270 -> m.setRotate(-90f)
            else -> return null
        }
        return m
    }

    /**
     * Decodes a picked photo Uri, applies EXIF orientation so portrait photos are upright,
     * center-crops into a 200x200 transparent RGBA canvas clipped to a 16%-inset circle,
     * and returns a PNG data URL (`<= 682,666` chars).
     */
    fun encodeCustomProfilePic(context: Context, uri: Uri): String? {
        return runCatching {
            val orientation = runCatching {
                context.contentResolver.openInputStream(uri)?.use { stream ->
                    ExifInterface(stream).getAttributeInt(
                        ExifInterface.TAG_ORIENTATION,
                        ExifInterface.ORIENTATION_NORMAL,
                    )
                }
            }.getOrNull() ?: ExifInterface.ORIENTATION_NORMAL

            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            context.contentResolver.openInputStream(uri)?.use {
                BitmapFactory.decodeStream(it, null, bounds)
            }
            val maxDim = maxOf(bounds.outWidth, bounds.outHeight)
            var sampleSize = 1
            while (maxDim / sampleSize > 800) {
                sampleSize *= 2
            }

            val decodeOpts = BitmapFactory.Options().apply { inSampleSize = sampleSize }
            val rawDecoded = context.contentResolver.openInputStream(uri)?.use {
                BitmapFactory.decodeStream(it, null, decodeOpts)
            } ?: return null

            val matrix = exifMatrix(orientation)
            val decoded = if (matrix != null) {
                val oriented = Bitmap.createBitmap(rawDecoded, 0, 0, rawDecoded.width, rawDecoded.height, matrix, true)
                if (oriented !== rawDecoded) rawDecoded.recycle()
                oriented
            } else {
                rawDecoded
            }

            val out = Bitmap.createBitmap(UPLOAD_CANVAS_PX, UPLOAD_CANVAS_PX, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(out)
            val margin = UPLOAD_CANVAS_PX * UPLOAD_INSET_FRAC
            val innerSize = UPLOAD_CANVAS_PX - 2f * margin
            val cx = UPLOAD_CANVAS_PX / 2f
            val cy = UPLOAD_CANVAS_PX / 2f
            val radius = innerSize / 2f

            val clipPath = Path().apply { addCircle(cx, cy, radius, Path.Direction.CW) }
            canvas.save()
            canvas.clipPath(clipPath)

            val srcSide = min(decoded.width, decoded.height)
            val srcLeft = (decoded.width - srcSide) / 2
            val srcTop = (decoded.height - srcSide) / 2
            val srcRect = Rect(srcLeft, srcTop, srcLeft + srcSide, srcTop + srcSide)
            val dstRect = Rect(
                margin.toInt(),
                margin.toInt(),
                (UPLOAD_CANVAS_PX - margin).toInt(),
                (UPLOAD_CANVAS_PX - margin).toInt(),
            )
            canvas.drawBitmap(decoded, srcRect, dstRect, Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG))
            canvas.restore()
            decoded.recycle()

            val baos = ByteArrayOutputStream()
            out.compress(Bitmap.CompressFormat.PNG, 100, baos)
            out.recycle()

            val dataUrl = "data:image/png;base64," + Base64.encodeToString(baos.toByteArray(), Base64.NO_WRAP)
            if (dataUrl.length <= MAX_DATA_URL_CHARS) dataUrl else null
        }.getOrNull()
    }
}
