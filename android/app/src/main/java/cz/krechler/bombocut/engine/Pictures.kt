// Pictures from files the way a phone's gallery shows them: turned as the camera said (EXIF), like iOS.
package cz.krechler.bombocut.engine

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import java.io.File

object Pictures {
    /** The turn and mirror a photo is stored with; null: none. */
    private fun turn(f: File): Matrix? {
        val o = runCatching { ExifInterface(f.path).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL) }.getOrDefault(1)
        val m = Matrix()
        when (o) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> m.setScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> m.setRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> m.setScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> { m.setRotate(90f); m.postScale(-1f, 1f) }
            ExifInterface.ORIENTATION_ROTATE_90 -> m.setRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> { m.setRotate(-90f); m.postScale(-1f, 1f) }
            ExifInterface.ORIENTATION_ROTATE_270 -> m.setRotate(-90f)
            else -> return null
        }
        return m
    }

    /** Width and height as it shows, 0 x 0 when it can't be read. */
    fun size(f: File): Pair<Int, Int> {
        val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(f.path, o)
        if (o.outWidth <= 0 || o.outHeight <= 0) return 0 to 0
        val v = turn(f)?.let { m -> FloatArray(9).also { m.getValues(it) } }
        // turned by a quarter: the skews are set, the scales are zero
        return if (v != null && kotlin.math.abs(v[Matrix.MSKEW_X]) > 0.5f) o.outHeight to o.outWidth else o.outWidth to o.outHeight
    }

    /** The upright picture, its long side at most about `side` pixels. */
    fun load(f: File, side: Int): Bitmap? {
        val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(f.path, o)
        if (o.outWidth <= 0 || o.outHeight <= 0) return null
        var sample = 1
        while (maxOf(o.outWidth, o.outHeight) / sample > side) sample *= 2
        val b = BitmapFactory.decodeFile(f.path, BitmapFactory.Options().apply { inSampleSize = sample }) ?: return null
        val m = turn(f) ?: return b
        return Bitmap.createBitmap(b, 0, 0, b.width, b.height, m, true)
    }
}
