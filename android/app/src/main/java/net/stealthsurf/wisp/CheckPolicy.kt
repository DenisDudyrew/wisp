package net.stealthsurf.wisp

internal object CheckPolicy {
    private val lte = Regex("""(?i)(?<!\p{L})LTE(?!\p{L})""")

    private val flag = Regex("""[\x{1F1E6}-\x{1F1FF}]{2}""")
    private val russian = Regex("""(?<!\p{L})(?:Россия|РФ|Russia|Russian Federation|RU|RUS)(?!\p{L})""", RegexOption.IGNORE_CASE)

    private fun isRussian(name: String): Boolean =
        flag.find(name)?.let { it.value == "🇷🇺" } ?: russian.containsMatchIn(name)

    fun eligible(name: String, mode: String, cellular: Boolean) =
        mode == "manual" || (!isRussian(name) && (cellular || !lte.containsMatchIn(name)))


    fun interval(mode: String, stableMs: Long, interactive: Boolean, saving: Boolean, metered: Boolean): Long {
        val base = when (mode) {
            "speed" -> 8_000L
            "stability", "manual" -> 20_000L
            else -> 10_000L
        }
        // Keep initial and post-retry checks responsive, even with the screen off.
        if (stableMs < 120_000L) return base
        return when {
            saving || !interactive -> minOf(30_000L, base * 3)
            metered || stableMs >= 3_600_000L -> minOf(25_000L, base * 2)
            else -> base
        }
    }

    fun allowScan(interactive: Boolean, saving: Boolean, metered: Boolean) =
        interactive && !saving && !metered
}
