// Every clip, layer and transition has its own video processor, all in one GL context (Media3 MultipleInputVideoGraph).
// A pass that read a second texture (a mask, a lookup table, the frame before) and left it bound made the next processor's
// video show another clip's picture: a cropped clip under a crossfade with a video layer over it. So a pass with two
// textures lets go of the second one right after it draws.
package cz.krechler.bombocut.engine

import android.opengl.GLES20

object GlTidy {
    fun secondTexture() {
        GLES20.glActiveTexture(GLES20.GL_TEXTURE1)
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, 0)
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
    }
    /** The Stage's passes read up to four textures: lets go of all but the first. */
    fun others() {
        for (u in 4 downTo 1) { GLES20.glActiveTexture(GLES20.GL_TEXTURE0 + u); GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, 0) }
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
    }
}
