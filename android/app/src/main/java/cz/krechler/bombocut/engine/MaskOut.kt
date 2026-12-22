package cz.krechler.bombocut.engine

/** A clip's mask as a file of its own (iOS MaskExporter.Mode): the subject only, or the matte (white on black). */
enum class MaskOut { none, cutout, matte }
