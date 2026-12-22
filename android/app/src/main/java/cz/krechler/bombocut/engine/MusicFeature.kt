// Ported from Bombocut/Engine/MusicFeature.swift: robo songs (made on the iPhone to cut to, never exported) are off since
// 1.4. A project that still has one opens without it, and an export never plays one.
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.Project

object MusicFeature {
    /** The project without its robo songs: as the editor opens it and as it is exported. */
    fun opening(p: Project): Project = if (p.audio.none { it.isRobo }) p else p.copy(audio = p.audio.filter { !it.isRobo })
}
