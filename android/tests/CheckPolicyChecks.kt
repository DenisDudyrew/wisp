package net.stealthsurf.wisp

fun main() {
    for (mode in listOf("auto", "speed", "stability", "manual")) {
        for (name in listOf("LTE", "NL-lte_2", "🇳🇱 #1 LtE 1", "LTE2")) {
            check(CheckPolicy.eligible(name, mode, true))
            check(CheckPolicy.eligible(name, mode, false) == (mode == "manual"))
        }
        for (name in listOf("🇷🇺 SMART-2 Россия", "🇷🇺 Moscow", "SMART-Россия [S+]", "RU-1", "Russia LTE", "рф")) {
            for (cellular in listOf(false, true)) {
                check(CheckPolicy.eligible(name, mode, cellular) == (mode == "manual"))
            }
        }
        check(CheckPolicy.eligible("🇳🇱 RU", mode, false))
        check(CheckPolicy.eligible("Cyprus", mode, false))
        check(CheckPolicy.eligible("FILTER", mode, false))
    }
    val modes = mapOf("auto" to 10_000L, "speed" to 8_000L, "manual" to 20_000L, "stability" to 20_000L)
    for ((mode, base) in modes) {
        for (flags in 0..7) {
            val screen = flags and 1 != 0
            val saver = flags and 2 != 0
            val metered = flags and 4 != 0
            fun interval(age: Long) = CheckPolicy.interval(mode, age, screen, saver, metered)
            check(interval(0) == base && interval(119_999) == base)
            check(CheckPolicy.allowScan(screen, saver, metered) == (flags == 1))
            check(interval(120_000) == when {
                !screen || saver -> minOf(30_000L, base * 3)
                metered -> minOf(25_000L, base * 2)
                else -> base
            })
            check(interval(3_600_000) in (base + 1)..30_000L)
        }
    }
    println("CheckPolicy: 32 combinations passed")
}
