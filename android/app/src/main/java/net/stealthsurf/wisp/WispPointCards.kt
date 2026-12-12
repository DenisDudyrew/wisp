package net.stealthsurf.wisp

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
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
    choose: () -> Unit,
    delete: (() -> Unit)?,
) {
    var detailed by rememberSaveable(point.id) { mutableStateOf(false) }
    OutlinedCard(
        onClick = choose,
        modifier = Modifier.fillMaxWidth().semantics { this.selected = selected },
        enabled = enabled,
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
            ProtocolTile(point.protocol, active)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        remember(point.name) { exitName(point.name) }, modifier = Modifier.weight(1f), fontWeight = FontWeight.Bold,
                        style = MaterialTheme.typography.titleSmall, color = Lime.text, maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Latency(ping, measuredAt != null)
                    if (selected) Text("✓", color = Lime.textMuted, modifier = Modifier.semantics { contentDescription = "Ручной выбор" })
                }
                Text(
                    point.protocol + if (detailed) "  ▴" else "  ▾", color = Lime.textMuted,
                    modifier = Modifier.fillMaxWidth().clickable(onClickLabel = "Подробности точки") { detailed = !detailed }.padding(vertical = 5.dp),
                    style = MaterialTheme.typography.bodySmall,
                )
                if (detailed) {
                    val endpoint = if (':' in point.server && !point.server.startsWith("[")) "[${point.server}]" else point.server
                    val transport = remember(point) {
                        org.json.JSONObject(point.singboxOutbound).optJSONObject("transport")?.optString("type")
                            ?: if (TcpEndpoint.forPoint(point) == null) "UDP" else "TCP"
                    }
                    MetadataText("$endpoint:${point.port} · $transport", Lime.textMuted)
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
    expanded: Boolean,
    searching: Boolean,
    enabled: Boolean,
    refreshing: Boolean,
    toggle: () -> Unit,
    openSupport: (String) -> Unit,
    refresh: () -> Unit,
    delete: () -> Unit,
) {
    val name = source?.name ?: "Ручные точки"
    val metadata = source?.metadata
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(12.dp),
        color = if (source != null) Lime.chip else Lime.segment,
        border = BorderStroke(1.dp, if (source != null) Lime.chipBorder else Lime.line),
    ) {
        Column(Modifier.padding(start = 11.dp, end = 7.dp, bottom = if (source == null) 0.dp else 11.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Row(
                    Modifier.weight(1f).heightIn(min = 48.dp)
                        .clickable(enabled = !searching, role = Role.Button, onClickLabel = if (expanded) "Свернуть" else "Развернуть", onClick = toggle),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(7.dp),
                ) {
                    if (!searching) WispIcon(if (expanded) Glyph.DOWN else Glyph.RIGHT, Lime.text, Modifier.size(13.dp))
                    Text(name, Modifier.weight(1f, fill = false), color = Lime.text, style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Text(count.toString(), color = Lime.chipText, fontFamily = FontFamily.Monospace,
                        style = MaterialTheme.typography.labelSmall)
                }
                if (source != null) {
                    metadata?.supportUrl?.let { url ->
                        CardAction(Glyph.SUPPORT, "Поддержка провайдера", Lime.chipText, true) { openSupport(url) }
                    }
                    if (refreshing) {
                        Box(Modifier.size(44.dp), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator(Modifier.size(17.dp), color = Lime.acid, strokeWidth = 2.dp)
                        }
                    } else {
                        CardAction(Glyph.REFRESH, "Обновить подписку", Lime.acid, enabled, refresh)
                    }
                    CardAction(Glyph.DELETE, "Удалить подписку", Lime.amber, enabled, delete)
                }
            }
            if (source != null) {
                Column(Modifier.padding(end = 4.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    var details by rememberSaveable(source.id) { mutableStateOf(false) }
                    Text(
                        "Следующее обновление: " + formatDate(source.nextRefreshAt, updatedFormatter) + if (details) "  ▴" else "  ▾",
                        Modifier.fillMaxWidth().clickable { details = !details }.padding(vertical = 5.dp),
                        style = MaterialTheme.typography.bodySmall, color = Lime.chipText,
                    )
                    metadata?.expiresAt?.takeIf { it < System.currentTimeMillis() }?.let {
                        MetadataText("Подписка истекла ${formatDate(it, expiresFormatter)}", Lime.error)
                    }
                    source.lastFailure?.let { MetadataText(it, Lime.amber) }
                    source.importWarning?.let { ExpandableNotice(it, Lime.amber) }
                    metadata?.announcement?.let { ExpandableNotice(it, Lime.textMuted) }
                    if (details) {
                        val updated = "Обновлено: ${formatDate(source.refreshedAt, updatedFormatter)}"
                        val period = metadata?.updateIntervalHours?.let { "Автообновление: $it ч" }
                        MetadataText(listOfNotNull(updated, period).joinToString("  ·  "), Lime.chipText)
                        metadata?.expiresAt?.takeIf { it >= System.currentTimeMillis() }?.let { expiration ->
                            MetadataText("Истекает: ${formatDate(expiration, expiresFormatter)}", Lime.textMuted)
                        }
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
                    }
                }
            }
        }
    }
}

@Composable
private fun ExpandableNotice(text: String, color: Color) {
    var open by rememberSaveable(text) { mutableStateOf(false) }
    var truncated by remember(text) { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().clickable(enabled = open || truncated) { open = !open }) {
        Text(text, color = color, style = MaterialTheme.typography.bodySmall,
            maxLines = if (open) Int.MAX_VALUE else 2, overflow = TextOverflow.Ellipsis,
            onTextLayout = { if (!open) truncated = it.hasVisualOverflow })
        if (open || truncated) MetadataText(if (open) "Свернуть" else "Читать полностью", Lime.chipText)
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
