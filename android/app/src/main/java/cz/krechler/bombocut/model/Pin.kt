// Ported from Bombocut/Model/Pin.swift (iOS ad3827a). Part 1: the stored data; PinPath math with tracking.
package cz.krechler.bombocut.model

import kotlinx.serialization.KeepGeneratedSerializer
import kotlinx.serialization.Serializable
import java.util.UUID

@KeepGeneratedSerializer @Serializable(with = PinSampleKeep::class)
data class PinSample(val t: Double, val x: Double, val y: Double, val a: Double, val z: Double, override val extra: Extra? = null) : Keeps

/** Track: an overlay stuck to a point of the footage under it. */
@KeepGeneratedSerializer @Serializable(with = OverlayPinKeep::class)
data class OverlayPin(
    val media: String? = null,
    @Serializable(with = UUIDSerializer::class) val clip: UUID? = null,
    val ref: Double,
    val samples: List<PinSample>,
    val position: Boolean = true,
    val rotation: Boolean = true,
    val scale: Boolean = true,
    val box: List<Double>? = null,
    override val extra: Extra? = null,
) : Keeps {
    val followsAnything: Boolean get() = position || rotation || scale
}
