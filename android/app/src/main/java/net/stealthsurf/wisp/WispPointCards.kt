package net.stealthsurf.wisp

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import uniffi.wisp_core.ConfigInfo
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

// Use only explicit provider labels. Never send endpoints to a geolocation service.
private val countries by lazy {
    Locale.getISOCountries().flatMap { code ->
        val country = Locale.Builder().setRegion(code).build()
        listOf(code, country.getDisplayCountry(Locale.ENGLISH), country.getDisplayCountry(Locale.forLanguageTag("ru")))
            .map { it.lowercase(Locale.ROOT) to code }
    }.toMap()
}

internal fun exitName(name: String): String {
    if (name.codePoints().anyMatch { it in 0x1F1E6..0x1F1FF }) return name
    val label = name.split(Regex("""\s*[|·,/–—]\s*|\s+-\s+"""), limit = 2).first().trim(' ', '[', ']')
    val code = countries[label.lowercase(Locale.ROOT)] ?: return name
    return code.map { String(Character.toChars(0x1F1E6 + (it - 'A'))) }.joinToString("") + " " + name
}

@Composable
internal fun PointRow(
    point: ConfigInfo,
    active: Boolean,
    selected: Boolean,
    checking: Boolean,
    enabled: Boolean,
    ping: Int?,
    measuredAt: Long?,
    preferred: Boolean,
    prefer: () -> Unit,
    summary: () -> String?,
    reason: String,
    automatic: Boolean,
    favorite: Boolean,
    pinned: Boolean,
    toggleFavorite: () -> Unit,
    togglePin: () -> Unit,
    manual: () -> Unit,
    choose: () -> Unit,
    delete: (() -> Unit)?,
) {
    var detailed by rememberSaveable(point.id) { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    OutlinedCard(
        modifier = Modifier.fillMaxWidth().semantics { this.selected = selected }
            .combinedClickable(enabled = enabled, onLongClick = { menu = true },
                onClick = { if (automatic) menu = true else choose() }),
        shape = RoundedCornerShape(14.dp),
        colors = CardDefaults.outlinedCardColors(
            containerColor = if (active) Lime.acid.copy(alpha = .08f) else Color.Transparent,
        ),
        border = BorderStroke(
            1.dp, if (active) Lime.acid.copy(alpha = .5f) else Lime.line,
        ),
    ) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Box {
                ProtocolTile(point.protocol, active)
                DropdownMenu(menu, { menu = false }) {
                    DropdownMenuItem(text = { Text(if (preferred) "Убрать предпочтение в Авто" else "Предпочитать в режиме Авто") },
                        onClick = { menu = false; prefer() })
                    DropdownMenuItem(text = { Text("Подключиться вручную") }, onClick = { menu = false; manual() })
                    DropdownMenuItem(text = { Text(if (favorite) "Убрать из избранного" else "В избранное") },
                        onClick = { menu = false; toggleFavorite() })
                    DropdownMenuItem(text = { Text(if (pinned) "Открепить" else "Закрепить") },
                        onClick = { menu = false; togglePin() })
                    DropdownMenuItem(text = { Text(if (detailed) "Скрыть подробности" else "Подробнее") },
                        onClick = { menu = false; detailed = !detailed })
                }
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        remember(point.name) { exitName(point.name) }, modifier = Modifier.weight(1f), fontWeight = FontWeight.Bold,
                        style = MaterialTheme.typography.titleSmall, color = Lime.text, maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (favorite) Text("★", color = Lime.amber)
                    Latency(ping, measuredAt != null)
                    if (selected && !automatic) Text("✓", color = Lime.textMuted, modifier = Modifier.semantics { contentDescription = "Ручной выбор" })
                }
                Text(
                    (if (pinned) "Закреплено · " else "") + point.protocol + if (detailed) "  ▴" else "  ▾", color = Lime.textMuted,
                    modifier = Modifier.fillMaxWidth().combinedClickable(enabled = enabled, onClickLabel = "Подробности точки",
                        onLongClick = { menu = true }, onClick = { detailed = !detailed }).padding(vertical = 5.dp),
                    style = MaterialTheme.typography.bodySmall,
                )
                if (detailed) {
                    val endpoint = if (':' in point.server && !point.server.startsWith("[")) "[${point.server}]" else point.server
                    val transport = remember(point) {
                        org.json.JSONObject(point.singboxOutbound).optJSONObject("transport")?.optString("type")
                            ?: if (TcpEndpoint.forPoint(point) == null) "UDP" else "TCP"
                    }
                    MetadataText("$endpoint:${point.port} · $transport", Lime.textMuted)
                    summary()?.let { MetadataText(it, Lime.textMuted) }
                    if (active) MetadataText(reason, Lime.textMuted)
                    else if (preferred) MetadataText("Предпочтительная точка в Авто", Lime.textMuted)
                    MetadataText(measuredAt?.let { "Замер: ${formatDate(it, updatedFormatter)}" } ?: "Нет замера", Lime.textMuted)
                }
                if (checking || active) {
                    Text(
                        if (checking) "Проверяется" else "Активная точка",
                        color = if (checking) Lime.amber else Lime.acid, style = MaterialTheme.typography.labelSmall,
                    )
                }
            }
            if (delete != null) {
                CardAction(Glyph.DELETE, "Удалить точку ${point.name}", Lime.amber, enabled, delete)
            }
        }
    }
}

@Composable
private fun ProtocolTile(protocol: String, selected: Boolean) {
    val label = when (protocol.lowercase()) {
        "vless" -> "VL"
        "vmess" -> "VM"
        "trojan" -> "TR"
        "hysteria2" -> "H2"
        "tuic" -> "TU"
        "wireguard" -> "WG"
        "anytls" -> "AT"
        "naive" -> "NA"
        "shadowsocks" -> "SS"
        "socks" -> "SK"
        "http", "https" -> "HT"
        else -> protocol.take(2).uppercase()
    }
    Surface(
        modifier = Modifier.size(40.dp), shape = RoundedCornerShape(10.dp),
        color = if (selected) Lime.acid else Lime.chip,
        border = BorderStroke(1.dp, if (selected) Lime.acid else Lime.chipBorder),
    ) {
        Box(contentAlignment = Alignment.Center) {
            Text(label, color = if (selected) Lime.acidDeep else Lime.chipText,
                style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.Bold)
        }
    }
}

@Composable
private fun Latency(ping: Int?, measured: Boolean) {
    val level = when {
        ping == null -> 0
        ping < 40 -> 4
        ping < 80 -> 3
        ping < 130 -> 2
        else -> 1
    }
    val color = Lime.pingColor(ping)
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
        Text(ping?.let { "$it мс" } ?: if (measured) "Нет связи" else "—", color = color, style = MaterialTheme.typography.labelSmall,
            fontFamily = FontFamily.Monospace, maxLines = 1)
        Row(Modifier.height(14.dp), verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(2.dp)) {
            listOf(6, 9, 12, 14).forEachIndexed { index, height ->
                Box(Modifier.size(3.dp, height.dp)
                    .background(if (index < level) color else Lime.text.copy(alpha = .12f), CircleShape))
            }
        }
    }
}

@Composable
internal fun PointGroupHeader(
    source: Subscription?,
    count: Int,
    alias: String?,
    availability: String?,
    expanded: Boolean,
    searching: Boolean,
    enabled: Boolean,
    refreshing: Boolean,
    toggle: () -> Unit,
    openSupport: (String) -> Unit,
    refresh: () -> Unit,
    delete: () -> Unit,
) {
    val name = alias ?: source?.name ?: "Ручные точки"
    val metadata = source?.metadata
    var details by rememberSaveable(source?.id) { mutableStateOf(false) }
    val days = metadata?.expiresAt?.let { kotlin.math.ceil((it - System.currentTimeMillis()) / 86_400_000.0).toInt() }
    val visible = expanded && details
    val announcement = metadata?.announcement?.trim()?.takeIf { expanded && it.isNotEmpty() }
    val notice = announcement
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(12.dp),
        color = if (source != null) Lime.chip else Lime.segment,
        border = BorderStroke(1.dp, if (source != null) Lime.chipBorder else Lime.line),
    ) {
        Column(Modifier.padding(start = 11.dp, end = 7.dp, bottom = if (visible || notice != null || (days ?: 4) <= 3) 7.dp else 0.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Row(
                    Modifier.weight(1f).heightIn(min = 48.dp)
                        .clickable(enabled = !searching, role = Role.Button, onClickLabel = if (expanded) "Свернуть" else "Развернуть", onClick = toggle),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(7.dp),
                ) {
                    if (!searching) WispIcon(if (expanded) Glyph.DOWN else Glyph.RIGHT, Lime.text, Modifier.size(13.dp))
                    Column(Modifier.weight(1f, fill = false)) {
                        Text(name, color = Lime.text, style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if (availability != null) Text(availability, color = Lime.chipText, style = MaterialTheme.typography.labelSmall)
                    }
                    Text(count.toString(), color = Lime.chipText, fontFamily = FontFamily.Monospace,
                        style = MaterialTheme.typography.labelSmall)
                }
                if (source != null) {
                    if (expanded && notice == null && !visible) {
                        SubscriptionDisclosure(false) { details = true }
                    }
                    if (refreshing) {
                        Box(Modifier.size(44.dp), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator(Modifier.size(17.dp), color = Lime.acid, strokeWidth = 2.dp)
                        }
                    } else {
                        CardAction(Glyph.REFRESH, "Обновить подписку", Lime.acid, enabled, refresh)
                    }
                }
            }
            if (source != null) {
                Column(Modifier.padding(end = 4.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    if (days != null && (visible || days <= 3)) {
                        MetadataText(if (days <= 0) "Подписка истекла" else "Осталось дней: $days · до ${formatDate(metadata.expiresAt!!, expiresFormatter)}",
                            if (days <= 3) Lime.amber else Lime.chipText)
                    }
                    if (notice != null) {
                        Text(notice, style = MaterialTheme.typography.bodySmall,
                            color = Lime.chipText,
                            maxLines = if (visible) Int.MAX_VALUE else 2, overflow = TextOverflow.Ellipsis)
                    }
                    if (visible) {
                        MetadataText("Следующее обновление: " + formatDate(source.nextRefreshAt, updatedFormatter), Lime.chipText)
                        val updated = "Обновлено: ${formatDate(source.refreshedAt, updatedFormatter)}"
                        val period = metadata?.updateIntervalHours?.let { "Автообновление: $it ч" }
                        MetadataText(updated, Lime.chipText)
                        period?.let { MetadataText(it, Lime.chipText) }
                        val used = metadata?.usedBytes
                        val total = metadata?.totalBytes
                        if (used != null || total != null) {
                            val usedLabel = used?.let(::formatBytes)
                            val totalLabel = total?.takeIf { it > 0 }?.let(::formatBytes)
                            val usage = when {
                                usedLabel != null && totalLabel != null -> "Трафик: $usedLabel / $totalLabel"
                                usedLabel != null && total == 0L -> "Трафик: $usedLabel / ∞"
                                usedLabel != null -> "Трафик: $usedLabel"
                                totalLabel != null -> "Лимит: $totalLabel"
                                else -> "Трафик без лимита"
                            }
                            MetadataText(usage, Lime.chipText)
                            if (used != null && total != null && total > 0) {
                                LinearProgressIndicator(
                                    progress = { (used.toDouble() / total).toFloat().coerceIn(0f, 1f) },
                                    modifier = Modifier.fillMaxWidth().height(4.dp),
                                    color = Lime.acid, trackColor = Lime.chipBorder, gapSize = 0.dp,
                                    drawStopIndicator = {},
                                )
                            }
                        }
                        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                            SubscriptionDisclosure(true) { details = false }
                            Row(Modifier.align(Alignment.CenterEnd)) {
                                metadata?.supportUrl?.let { url ->
                                    CardAction(Glyph.SUPPORT, "Поддержка провайдера", Lime.chipText, true) { openSupport(url) }
                                }
                                CardAction(Glyph.DELETE, "Удалить подписку", Lime.amber, enabled, delete)
                            }
                        }
                    }
                    if (expanded && notice != null && !visible) {
                        SubscriptionDisclosure(visible, Modifier.align(Alignment.CenterHorizontally)) { details = !details }
                    }
                }
            }
        }
    }
}

@Composable
private fun SubscriptionDisclosure(open: Boolean, modifier: Modifier = Modifier, toggle: () -> Unit) {
    val label = if (open) "Свернуть сведения о подписке" else "Развернуть сведения о подписке"
    Box(modifier.semantics { contentDescription = label }.clickable(role = Role.Button, onClick = toggle)
        .size(56.dp, 36.dp), contentAlignment = Alignment.Center) {
        Row(Modifier.size(42.dp, 22.dp).background(Lime.ink.copy(alpha = .5f), CircleShape),
            horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
            if (open) WispIcon(Glyph.DOWN, Lime.acid, Modifier.size(16.dp).rotate(180f))
            else repeat(3) { Box(Modifier.padding(horizontal = 2.dp).size(4.dp).background(Lime.acid, CircleShape)) }
        }
    }
}

@Composable
internal fun CardAction(glyph: Glyph, description: String, color: Color, enabled: Boolean = true, onClick: () -> Unit) {
    IconButton(
        onClick = onClick, enabled = enabled, modifier = Modifier.size(44.dp).semantics { contentDescription = description },
    ) {
        WispIcon(glyph, if (enabled) color else Lime.textFaint)
    }
}

@Composable
private fun MetadataText(text: String, color: Color, modifier: Modifier = Modifier) {
    Text(text, modifier, style = MaterialTheme.typography.bodySmall, color = color)
}

private val updatedFormatter = DateTimeFormatter.ofPattern("dd.MM.yyyy HH:mm")
private val expiresFormatter = DateTimeFormatter.ofPattern("dd.MM.yyyy")
private fun formatDate(millis: Long, formatter: DateTimeFormatter) =
    Instant.ofEpochMilli(millis).atZone(ZoneId.systemDefault()).format(formatter)

private fun formatBytes(bytes: Long): String {
    val units = listOf("Б", "КБ", "МБ", "ГБ", "ТБ", "ПБ", "ЭБ")
    var index = 0
    var value = bytes.toDouble()
    while (value >= 1_000 && index < units.lastIndex) {
        value /= 1_000
        index++
    }
    val pattern = if (value % 1.0 < .05 || value >= 100 || index == 0) "%.0f" else "%.1f"
    return String.format(Locale.forLanguageTag("ru"), pattern, value) + " " + units[index]
}
