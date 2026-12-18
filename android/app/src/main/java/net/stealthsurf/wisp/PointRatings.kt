package net.stealthsurf.wisp

import android.content.Context
import kotlin.math.abs
import kotlin.math.exp

internal data class QualitySample(val time: Long, val ping: Int?, val seconds: Long?) {
    fun encode() = "$time,${ping ?: -1},${seconds ?: -1}"
}

internal fun qualityScore(data: List<QualitySample>, mode: String, now: Long): Double {
    val weights = when (mode) {
        "speed" -> listOf(20, 5, 65, 10)
        "stability" -> listOf(40, 40, 5, 15)
        else -> listOf(30, 25, 20, 10)
    }
    var sum = 15.0
    var total = 30.0
    var previous: Int? = null
    for (sample in data) {
        val age = exp((sample.time - now) / 172800000.0)
        fun add(index: Int, quality: Double) {
            sum += weights[index] * age * quality
            total += weights[index] * age
        }
        val ping = sample.ping
        add(0, if (ping == null) 0.0 else 1.0)
        sample.seconds?.let { add(1, (it / 600.0).coerceAtMost(1.0)) }
        if (ping != null) {
            add(2, 100.0 / (100.0 + ping))
            previous?.let { add(3, 30.0 / (30.0 + abs(it - ping))) }
        }
        previous = ping
    }
    return sum / total
}

internal class PointRatings(context: Context) {
    private val store = context.getSharedPreferences("wisp-ratings", Context.MODE_PRIVATE)
    private fun samples(network: String, tag: String, now: Long): List<QualitySample> =
        store.getString("$network/$tag/samples", null).orEmpty().split(';').mapNotNull { row ->
            val values = row.split(',').mapNotNull { it.toLongOrNull() }
            if (values.size != 3 || now - values[0] !in 0L until 604800000L) null
            else QualitySample(values[0], values[1].takeIf { it >= 0 }?.toInt(), values[2].takeIf { it >= 0 })
        }

    fun order(tags: List<String>, network: String?, mode: String, preferred: String?): List<String> {
        if (network == null) return tags
        val now = System.currentTimeMillis()
        val ranks = tags.associateWith { tag ->
            val data = samples(network, tag, now)
            val last = data.lastOrNull()
            val priority = when {
                last != null && last.ping == null && now - last.time < 300000 -> 2
                mode == "auto" && tag == preferred -> 0
                else -> 1
            }
            priority to qualityScore(data, mode, now)
        }
        return tags.sortedWith(compareBy<String> { ranks.getValue(it).first }
            .thenByDescending { ranks.getValue(it).second }
            .thenBy { store.getInt("$network/$it", 3) }.thenBy { it })
    }

    fun recordPass(network: String?, passing: Map<String, Int>, failed: Set<String>, seconds: Long? = null) {
        if (network == null || passing.isEmpty()) return
        val now = System.currentTimeMillis()
        val edit = store.edit().putString("network", network)
        for (tag in passing.keys + failed) {
            val ping = passing[tag]
            val sample = QualitySample(now, ping, if (ping == null) 0L else seconds)
            val data = (samples(network, tag, now) + sample).takeLast(64)
            edit.putString("$network/$tag/samples", data.joinToString(";") { it.encode() })
        }
        edit.apply()
    }

    fun summary(tag: String): String? {
        val network = store.getString("network", null) ?: return null
        val data = samples(network, tag, System.currentTimeMillis())
        if (data.size < 5) return null
        return "Последняя сеть · успешные проверки за 7 дней: ${data.count { it.ping != null } * 100 / data.size}% из ${data.size}"
    }

    fun switched(from: String, to: String) {
        val time = java.text.DateFormat.getDateTimeInstance().format(java.util.Date())
        store.edit().putString("switches", (listOf("$time · $from → $to") + switches()).take(5).joinToString("\n")).apply()
    }

    fun switches() = store.getString("switches", null)?.lines().orEmpty()
    fun reset() = store.edit().clear().apply()
}

internal fun modeHint(mode: String) = when (mode) {
    "speed" -> "Приоритет низкой задержки"
    "stability" -> "Приоритет долгих сессий без сбоев"
    "manual" -> "Только выбранная точка"
    else -> "Баланс задержки и надёжности"
}
