package net.stealthsurf.wisp

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import uniffi.wisp_core.ConfigInfo
import java.util.Locale

internal fun Set<String>.toggle(id: String) = if (contains(id)) this - id else this + id

private fun country(name: String): String {
    val flag = exitName(name).codePoints().filter { it in 0x1F1E6..0x1F1FF }.limit(2).toArray()
    if (flag.size != 2) return "Не указана"
    val code = flag.map { ('A'.code + it - 0x1F1E6).toChar() }.joinToString("")
    return Locale.Builder().setRegion(code).build().getDisplayCountry(Locale.forLanguageTag("ru"))
}

internal data class PointFilters(
    val collection: String = "",
    val region: String = "",
    val protocol: String = "",
    val availability: String = "",
) {
    companion object {
        val saver = listSaver<PointFilters, String>(
            save = { listOf(it.collection, it.region, it.protocol, it.availability) },
            restore = { PointFilters(it[0], it[1], it[2], it[3]) },
        )
    }

    val label = listOf(collection, region, protocol, availability).filter { it.isNotEmpty() }.joinToString(" · ")
    val active = label.isNotEmpty()

    fun accepts(point: ConfigInfo, favorites: Set<String>, recent: List<String>, ping: Int?, measured: Boolean): Boolean {
        if (collection == "Избранное" && point.id !in favorites) return false
        if (collection == "Недавние" && point.id !in recent) return false
        if (protocol.isNotEmpty() && protocol != point.protocol) return false
        if (region.isNotEmpty() && region != country(point.name)) return false
        return availability.isEmpty() || availability == when {
            ping != null -> "Доступны"
            measured -> "Недоступны"
            else -> "Без замера"
        }
    }
}

@Composable
private fun FilterChoice(title: String, value: String, choices: List<String>, change: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        OutlinedButton(onClick = { open = true }, modifier = Modifier.fillMaxWidth()) {
            Text("$title · " + value.ifEmpty { "Все" } + "  ▾")
        }
        DropdownMenu(open, { open = false }) {
            (listOf("") + choices).forEach { item ->
                DropdownMenuItem(text = { Text(item.ifEmpty { "Все" }) }, onClick = { change(item); open = false })
            }
        }
    }
}

@Composable
internal fun FilterDialog(points: List<ConfigInfo>, initial: PointFilters, dismiss: () -> Unit, apply: (PointFilters) -> Unit) {
    var draft by remember { mutableStateOf(initial) }
    val regions = remember(points) { points.map { country(it.name) }.distinct().sorted() }
    val protocols = remember(points) { points.map { it.protocol }.distinct().sorted() }
    AlertDialog(onDismissRequest = dismiss, title = { Text("Фильтры точек") }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            FilterChoice("Подборка", draft.collection, listOf("Избранное", "Недавние")) { draft = draft.copy(collection = it) }
            FilterChoice("Страна", draft.region, regions) { draft = draft.copy(region = it) }
            FilterChoice("Протокол", draft.protocol, protocols) { draft = draft.copy(protocol = it) }
            FilterChoice("Доступность", draft.availability, listOf("Доступны", "Недоступны", "Без замера")) {
                draft = draft.copy(availability = it)
            }
            TextButton(onClick = { draft = PointFilters() }) { Text("Сбросить всё") }
        }
    }, confirmButton = { TextButton(onClick = { apply(draft) }) { Text("Применить") } },
        dismissButton = { TextButton(onClick = dismiss) { Text("Отмена") } })
}
