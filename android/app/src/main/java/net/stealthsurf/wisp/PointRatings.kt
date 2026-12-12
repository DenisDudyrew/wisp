package net.stealthsurf.wisp

import android.content.Context

internal class PointRatings(context: Context) {
    private val store = context.getSharedPreferences("wisp-ratings", Context.MODE_PRIVATE)

    private fun key(network: String, point: String) = "$network/$point"
    private fun rating(network: String, point: String) = store.getInt(key(network, point), 3)
    private fun checked(network: String, point: String) = store.getLong(key(network, point) + "/checked", 0)

    fun order(tags: List<String>, network: String?): List<String> {
        if (network == null) return tags
        return tags.sortedWith(compareBy({ rating(network, it) }, { checked(network, it) }, { it }))
    }

    fun recordPass(network: String?, reachable: Set<String>, failed: Set<String>, background: Boolean = false) {
        if (network == null || reachable.isEmpty() && failed.isEmpty()) return
        val now = System.currentTimeMillis()
        val edit = store.edit()
        (reachable + failed).forEach { edit.putLong(key(network, it) + "/checked", now) }
        if (reachable.isNotEmpty()) {
            failed.forEach { edit.putInt(key(network, it), (rating(network, it) + 1).coerceAtMost(5)) }
            if (background) reachable.filter { rating(network, it) > 3 }
                .forEach { edit.putInt(key(network, it), rating(network, it) - 1) }
        }
        edit.apply()
    }

    fun reward(network: String?, point: String) {
        if (network == null) return
        store.edit().putInt(key(network, point), (rating(network, point) - 1).coerceAtLeast(1)).apply()
    }
}
