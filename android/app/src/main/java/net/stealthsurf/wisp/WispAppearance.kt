package net.stealthsurf.wisp

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.dp

// Keep these colors in sync with macos/Shared/LimeTheme.swift.
internal object Lime {
    val ink = Color(0xFF111310)
    val panel = Color(0xFF1A1D18)
    val line = Color(0xFF30352C)
    val acid = Color(0xFFD4F58A)
    val acidDim = Color(0xFFA9C96A)
    val acidDeep = Color(0xFF243313)
    val amber = Color(0xFFE9C17C)
    val text = Color(0xFFEFF1E9)
    val textMuted = Color(0xFF8E9588)
    val textFaint = Color(0xFF77816C)
    val chip = Color(0xFF293323)
    val chipBorder = Color(0xFF3A482E)
    val chipText = Color(0xFFAEBE9C)
    val toast = Color(0xFF303F25)
    val toastBorder = Color(0xFF627E47)
    val segment = Color(0xFF151812)
    val error = Color(0xFFF0B2A9)
    val connectGradient = Brush.linearGradient(listOf(Color(0xFFE0FFA2), acid, Color(0xFFA9CF5E)))

    val scheme = darkColorScheme(
        primary = acid,
        onPrimary = acidDeep,
        primaryContainer = chip,
        onPrimaryContainer = acid,
        secondary = acidDim,
        secondaryContainer = chip,
        onSecondaryContainer = chipText,
        background = ink,
        surface = panel,
        surfaceVariant = chip,
        surfaceContainerHigh = panel,
        onSurface = text,
        onSurfaceVariant = textMuted,
        outline = chipBorder,
        outlineVariant = line,
        error = error,
    )

    fun pingColor(ping: Int?) = when {
        ping == null -> textFaint
        ping < 40 -> acid
        ping < 80 -> Color(0xFFC9E29B)
        ping < 130 -> amber
        else -> error
    }
}

internal enum class Glyph { DOWN, RIGHT, SUPPORT, REFRESH, DELETE, SEARCH, CLOSE }

@Composable
internal fun WispIcon(glyph: Glyph, color: Color, modifier: Modifier = Modifier) {
    Canvas(modifier.size(20.dp)) {
        fun point(x: Float, y: Float) = Offset(size.width * x, size.height * y)
        val width = size.width * 0.075f
        fun line(x1: Float, y1: Float, x2: Float, y2: Float) {
            drawLine(color, point(x1, y1), point(x2, y2), width, StrokeCap.Round)
        }
        when (glyph) {
            Glyph.DOWN -> {
                line(.18f, .34f, .5f, .67f)
                line(.5f, .67f, .82f, .34f)
            }
            Glyph.RIGHT -> {
                line(.36f, .19f, .68f, .5f)
                line(.68f, .5f, .36f, .81f)
            }
            Glyph.SUPPORT -> {
                line(.08f, .40f, .92f, .12f)
                line(.92f, .12f, .63f, .91f)
                line(.63f, .91f, .44f, .57f)
                line(.44f, .57f, .08f, .40f)
                line(.44f, .57f, .92f, .12f)
            }
            Glyph.REFRESH -> {
                drawArc(color, 10f, 280f, false, point(.16f, .20f),
                    Size(size.width * .67f, size.height * .67f), style = Stroke(width, cap = StrokeCap.Round))
                line(.63f, .10f, .72f, .28f)
                line(.72f, .28f, .52f, .32f)
            }
            Glyph.DELETE -> {
                line(.16f, .25f, .84f, .25f)
                line(.38f, .24f, .41f, .12f)
                line(.41f, .12f, .59f, .12f)
                line(.59f, .12f, .62f, .24f)
                line(.26f, .29f, .3f, .88f)
                line(.3f, .88f, .7f, .88f)
                line(.7f, .88f, .74f, .29f)
                line(.44f, .41f, .44f, .73f)
                line(.56f, .41f, .56f, .73f)
            }
            Glyph.SEARCH -> {
                drawCircle(color, size.width * .27f, point(.40f, .40f), style = Stroke(width))
                line(.60f, .60f, .87f, .87f)
            }
            Glyph.CLOSE -> {
                line(.22f, .22f, .78f, .78f)
                line(.78f, .22f, .22f, .78f)
            }
        }
    }
}
