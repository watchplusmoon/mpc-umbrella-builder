#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="${1:-vlc-android}"

if [ ! -d "$REPO_DIR" ]; then
  git clone --depth 1 https://github.com/videolan/vlc-android.git "$REPO_DIR"
fi

cd "$REPO_DIR"

python3 - << 'PY'
import pathlib, re

# 1. Remove missing native subprojects (:libvlcjni:libvlc, :medialibrary) from settings.gradle
settings_path = pathlib.Path("settings.gradle")
if settings_path.exists():
    out_lines = []
    for line in settings_path.read_text(encoding="utf-8").splitlines():
        if re.match(r"^\s*include\s+", line):
            mods = re.findall(r"""['"]([^'"]+)['"]""", line)
            kept = []
            for m in mods:
                if m in (":libvlcjni:libvlc", ":medialibrary"):
                    continue
                rel = m.lstrip(":").replace(":", "/")
                if pathlib.Path(rel).is_dir():
                    kept.append(f"'{m}'")
            if kept:
                out_lines.append("include " + ", ".join(kept))
        else:
            out_lines.append(line)
    settings_path.write_text("\n".join(out_lines) + "\n", encoding="utf-8")
    print("Cleaned settings.gradle")

# 2. Redirect any local :libvlcjni:libvlc or :medialibrary project refs to Maven Central prebuilt AARs
for bg in pathlib.Path("application").rglob("build.gradle*"):
    txt = bg.read_text(encoding="utf-8")
    new_txt = re.sub(
        r"""project\s*\(\s*['"]:libvlcjni:libvlc['"]\s*\)""",
        '"org.videolan.android:libvlc-all:$rootProject.ext.libvlcVersion"',
        txt,
    )
    new_txt = re.sub(
        r"""project\s*\(\s*['"]:medialibrary['"]\s*\)""",
        '"org.videolan.android:medialibrary-all:$rootProject.ext.medialibraryVersion"',
        new_txt,
    )
    if new_txt != txt:
        bg.write_text(new_txt, encoding="utf-8")
        print(f"Redirected native deps to Maven Central in {bg}")

# 3. Rebrand applicationId to org.mpc.umbrella
for gf in [
    pathlib.Path("build.gradle"),
    pathlib.Path("build.gradle.kts"),
    pathlib.Path("application/app/build.gradle"),
    pathlib.Path("application/app/build.gradle.kts"),
]:
    if gf.exists():
        txt = gf.read_text(encoding="utf-8")
        new_txt = txt.replace('"org.videolan.vlc"', '"org.mpc.umbrella"').replace("'org.videolan.vlc'", "'org.mpc.umbrella'")
        if new_txt != txt:
            gf.write_text(new_txt, encoding="utf-8")
            print(f"Updated appId in {gf}")

# 4. Rename displayed app name to MPC Umbrella
for strings_xml in pathlib.Path("application").rglob("strings.xml"):
    s = strings_xml.read_text(encoding="utf-8")
    if 'name="app_name_full"' in s or 'name="app_name"' in s:
        s = re.sub(r'(<string name="app_name_full"[^>]*>).*?(</string>)', r'\1MPC Umbrella\2', s)
        s = re.sub(r'(<string name="app_name"[^>]*>).*?(</string>)', r'\1MPC Umbrella\2', s)
        strings_xml.write_text(s, encoding="utf-8")

# 5. Apply Media Player Classic (MPC-HC) dark graphite + steel-blue palette
mpc_colors = {
    "orange500": "#3399FF",
    "orange600": "#2680EB",
    "orange700": "#1F6FD0",
    "orange800": "#1A5FB4",
    "orange400": "#55AAFF",
    "orange300": "#77BBFF",
    "orange200": "#99CCFF",
    "grey900": "#1E1E1E",
    "grey850": "#252526",
    "grey800": "#2D2D30",
    "black": "#141414",
}

for color_xml in pathlib.Path("application").rglob("colors.xml"):
    c = color_xml.read_text(encoding="utf-8")
    changed = False
    for name, hex_val in mpc_colors.items():
        new_c = re.sub(rf'(<color name="{name}"[^>]*>).*?(</color>)', rf'\1{hex_val}\2', c)
        if new_c != c:
            c = new_c
            changed = True
    if changed:
        color_xml.write_text(c, encoding="utf-8")

# 6. Inject GPU-accelerated live White Balance controller (preserves MediaCodec HW decoding)
wb_dir = pathlib.Path("application/vlc-android/src/org/videolan/vlc/gui/video")
wb_file = wb_dir / "MpcWhiteBalanceController.kt"
wb_file.write_text("""package org.videolan.vlc.gui.video

import android.app.Activity
import android.graphics.Color
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.RenderEffect
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.view.Gravity
import android.view.TextureView
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.SeekBar
import android.widget.TextView
import kotlin.math.ln
import kotlin.math.pow

class MpcWhiteBalanceController(
    private val activity: Activity,
    private val videoContainer: ViewGroup
) {
    private var kelvin: Int = 6500
    private var tint: Int = 0
    private var panelView: LinearLayout? = null
    private var triggerBtn: Button? = null

    fun attachOverlayButton(rootOverlay: ViewGroup) {
        if (triggerBtn != null) return
        val btn = Button(activity).apply {
            text = "WB"
            textSize = 12f
            setTextColor(Color.WHITE)
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#CC2D2D30"))
                setStroke(2, Color.parseColor("#FF3399FF"))
                cornerRadius = 8f
            }
            setPadding(24, 10, 24, 10)
            setOnClickListener { togglePanel(rootOverlay) }
        }
        val lp = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.WRAP_CONTENT,
            FrameLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            gravity = Gravity.TOP or Gravity.END
            topMargin = 110
            marginEnd = 28
        }
        rootOverlay.addView(btn, lp)
        triggerBtn = btn
    }

    fun togglePanel(rootOverlay: ViewGroup) {
        val existing = panelView
        if (existing != null) {
            existing.visibility = if (existing.visibility == View.VISIBLE) View.GONE else View.VISIBLE
            return
        }

        val panel = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(32, 24, 32, 24)
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#E61E1E1E"))
                setStroke(2, Color.parseColor("#FF4A4A4F"))
                cornerRadius = 10f
            }
        }

        val title = TextView(activity).apply {
            text = "MPC Umbrella - Live White Balance"
            setTextColor(Color.parseColor("#FF3399FF"))
            textSize = 14f
        }
        panel.addView(title)

        val kelvinLabel = TextView(activity).apply {
            text = "Temperature: ${kelvin}K"
            setTextColor(Color.WHITE)
            setPadding(0, 14, 0, 4)
        }
        val kelvinSeek = SeekBar(activity).apply {
            max = 7500
            progress = kelvin - 2500
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(sb: SeekBar?, p: Int, fromUser: Boolean) {
                    kelvin = 2500 + p
                    kelvinLabel.text = "Temperature: ${kelvin}K"
                    applyWhiteBalance()
                }
                override fun onStartTrackingTouch(sb: SeekBar?) {}
                override fun onStopTrackingTouch(sb: SeekBar?) {}
            })
        }
        panel.addView(kelvinLabel)
        panel.addView(kelvinSeek)

        val tintLabel = TextView(activity).apply {
            text = "Tint (G / M): $tint"
            setTextColor(Color.WHITE)
            setPadding(0, 14, 0, 4)
        }
        val tintSeek = SeekBar(activity).apply {
            max = 100
            progress = tint + 50
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(sb: SeekBar?, p: Int, fromUser: Boolean) {
                    tint = p - 50
                    tintLabel.text = "Tint (G / M): $tint"
                    applyWhiteBalance()
                }
                override fun onStartTrackingTouch(sb: SeekBar?) {}
                override fun onStopTrackingTouch(sb: SeekBar?) {}
            })
        }
        panel.addView(tintLabel)
        panel.addView(tintSeek)

        val actionsRow = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(0, 16, 0, 0)
        }
        val resetBtn = Button(activity).apply {
            text = "Reset 6500K"
            setTextColor(Color.WHITE)
            setBackgroundColor(Color.parseColor("#FF2D2D30"))
            setOnClickListener {
                kelvin = 6500
                tint = 0
                kelvinSeek.progress = 4000
                tintSeek.progress = 50
                applyWhiteBalance()
            }
        }
        val closeBtn = Button(activity).apply {
            text = "Hide"
            setTextColor(Color.WHITE)
            setBackgroundColor(Color.parseColor("#FF3399FF"))
            setOnClickListener { panel.visibility = View.GONE }
        }
        actionsRow.addView(resetBtn)
        actionsRow.addView(closeBtn)
        panel.addView(actionsRow)

        val lp = FrameLayout.LayoutParams(
            720,
            FrameLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            gravity = Gravity.TOP or Gravity.END
            topMargin = 200
            marginEnd = 28
        }
        rootOverlay.addView(panel, lp)
        panelView = panel
    }

    fun applyWhiteBalance() {
        val targetView: View = findTextureView(videoContainer) ?: videoContainer
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return

        if (kelvin == 6500 && tint == 0) {
            targetView.setRenderEffect(null)
            return
        }

        val (refR, refG, refB) = kelvinToRgb(6500)
        val (rawR, rawG, rawB) = kelvinToRgb(kelvin)

        val rGain = (rawR / refR).coerceIn(0.4f, 1.8f)
        val gBase = (rawG / refG).coerceIn(0.4f, 1.8f)
        val bGain = (rawB / refB).coerceIn(0.4f, 1.8f)
        val gGain = (gBase * (1.0f - (tint / 250.0f))).coerceIn(0.4f, 1.8f)

        val cm = ColorMatrix(floatArrayOf(
            rGain, 0f,    0f,    0f, 0f,
            0f,    gGain, 0f,    0f, 0f,
            0f,    0f,    bGain, 0f, 0f,
            0f,    0f,    0f,    1f, 0f
        ))
        targetView.setRenderEffect(
            RenderEffect.createColorFilterEffect(ColorMatrixColorFilter(cm))
        )
    }

    private fun findTextureView(group: ViewGroup): TextureView? {
        for (i in 0 until group.childCount) {
            val child = group.getChildAt(i)
            if (child is TextureView) return child
            if (child is ViewGroup) {
                findTextureView(child)?.let { return it }
            }
        }
        return null
    }

    private fun kelvinToRgb(k: Int): Triple<Float, Float, Float> {
        val temp = (k / 100.0).coerceIn(10.0, 400.0)
        val r = if (temp <= 66.0) 255.0 else 329.698727446 * (temp - 60.0).pow(-0.1332047592)
        val g = if (temp <= 66.0) {
            99.4708025861 * ln(temp) - 161.1195681661
        } else {
            288.1221695283 * (temp - 60.0).pow(-0.0755148492)
        }
        val b = when {
            temp >= 66.0 -> 255.0
            temp <= 19.0 -> 0.0
            else -> 138.5177312231 * ln(temp - 10.0) - 305.0447927307
        }
        return Triple(
            r.coerceIn(1.0, 255.0).toFloat(),
            g.coerceIn(1.0, 255.0).toFloat(),
            b.coerceIn(1.0, 255.0).toFloat()
        )
    }
}
""", encoding="utf-8")

# 7. Wire TextureView mode + MpcWhiteBalanceController into VideoPlayerActivity.kt
vpa_path = wb_dir / "VideoPlayerActivity.kt"
vpa = vpa_path.read_text(encoding="utf-8")

if "mpcWhiteBalance" not in vpa:
    vpa = re.sub(
        r'(var videoLayout:\s*VLCVideoLayout\?\s*=\s*null)',
        r'\1\n    private var mpcWhiteBalance: MpcWhiteBalanceController? = null',
        vpa,
        count=1,
    )
    vpa = re.sub(
        r'attachViews\(\s*([^,]+),\s*([^,]+),\s*([^,]+),\s*USE_TEXTURE_VIEW\s*\)',
        r'attachViews(\1, \2, \3, true)',
        vpa,
    )
    anchor = "videoLayout = findViewById(R.id.video_layout)"
    if anchor in vpa:
        vpa = vpa.replace(
            anchor,
            anchor + "\n        val overlayRoot = findViewById<android.view.ViewGroup>(android.R.id.content)\n"
                     "        videoLayout?.let { vl ->\n"
                     "            mpcWhiteBalance = MpcWhiteBalanceController(this, vl).also { it.attachOverlayButton(overlayRoot) }\n"
                     "        }",
            1,
        )
    vpa_path.write_text(vpa, encoding="utf-8")

print("MPC_UMBRELLA_PATCH_COMPLETE")
PY
