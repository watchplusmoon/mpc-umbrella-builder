#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="${1:-vlc-android}"

if [ ! -d "$REPO_DIR" ]; then
  git clone --depth 1 https://github.com/videolan/vlc-android.git "$REPO_DIR"
fi

cd "$REPO_DIR"

python3 - << 'PY'
import pathlib, re, zlib, struct, math

# ==============================================================================
# 1. Remove missing native subprojects from settings.gradle(.kts)
# ==============================================================================
def filter_mods(mods, is_kts):
    kept = []
    for m in mods:
        if "libvlcjni" in m or m == ":medialibrary":
            continue
        rel = m.lstrip(":").replace(":", "/")
        if pathlib.Path(rel).is_dir():
            kept.append(f'"{m}"' if is_kts else f"'{m}'")
    if not kept:
        return "// removed missing native modules"
    return ("include(" + ", ".join(kept) + ")") if is_kts else ("include " + ", ".join(kept))

cleaned_any_settings = False
for sp in (pathlib.Path("settings.gradle.kts"), pathlib.Path("settings.gradle")):
    if not sp.exists():
        continue
    is_kts = sp.name.endswith(".kts")
    txt = sp.read_text(encoding="utf-8")
    txt = re.sub(
        r"\binclude\s*\([^)]*\)",
        lambda m: filter_mods(re.findall(r"""['"]([^'"]+)['"]""", m.group(0)), is_kts),
        txt,
        flags=re.DOTALL,
    )
    txt = re.sub(
        r"^[ \t]*include[ \t]+[^\n(]+",
        lambda m: filter_mods(re.findall(r"""['"]([^'"]+)['"]""", m.group(0)), is_kts),
        txt,
        flags=re.MULTILINE,
    )
    final_lines = []
    for line in txt.splitlines():
        stripped = line.lstrip()
        if not stripped.startswith("//") and (
            "libvlcjni" in line or '":medialibrary"' in line or "':medialibrary'" in line
        ):
            final_lines.append("// " + line)
        else:
            final_lines.append(line)
    txt = "\n".join(final_lines) + "\n"
    sp.write_text(txt, encoding="utf-8")
    active = "\n".join(l for l in txt.splitlines() if not l.lstrip().startswith("//"))
    assert "libvlcjni" not in active, f"ERROR: libvlcjni still active in {sp}"
    cleaned_any_settings = True
    print(f"Cleaned {sp}")

assert cleaned_any_settings, "ERROR: Neither settings.gradle.kts nor settings.gradle found!"

# ==============================================================================
# 2. Redirect native project refs to Maven Central prebuilt AARs
# ==============================================================================
for bg in list(pathlib.Path(".").rglob("build.gradle")) + list(pathlib.Path(".").rglob("build.gradle.kts")):
    if any(part in ("libvlcjni", "medialibrary") for part in bg.parts):
        continue
    txt = bg.read_text(encoding="utf-8")
    new_txt = re.sub(
        r"""project\s*\(\s*['"]:libvlcjni:libvlc['"]\s*\)""",
        '"org.videolan.android:libvlc-all:3.7.6"',
        txt,
    )
    new_txt = re.sub(
        r"""project\s*\(\s*['"]:medialibrary['"]\s*\)""",
        '"org.videolan.android:medialibrary-all:0.13.22"',
        new_txt,
    )
    new_txt = new_txt.replace("projects.libvlcjni.libvlc", '"org.videolan.android:libvlc-all:3.7.6"')
    new_txt = new_txt.replace("projects.medialibrary", '"org.videolan.android:medialibrary-all:0.13.22"')
    if new_txt != txt:
        bg.write_text(new_txt, encoding="utf-8")

# ==============================================================================
# 3. Rebrand applicationId & app display name to MPC Umbrella
# ==============================================================================
for gf in [
    pathlib.Path("build.gradle"),
    pathlib.Path("build.gradle.kts"),
    pathlib.Path("application/app/build.gradle"),
    pathlib.Path("application/app/build.gradle.kts"),
    pathlib.Path("gradle/libs.versions.toml"),
]:
    if gf.exists():
        txt = gf.read_text(encoding="utf-8")
        new_txt = txt.replace('"org.videolan.vlc"', '"org.mpc.umbrella"').replace("'org.videolan.vlc'", "'org.mpc.umbrella'")
        if new_txt != txt:
            gf.write_text(new_txt, encoding="utf-8")

for strings_xml in pathlib.Path("application").rglob("strings.xml"):
    s = strings_xml.read_text(encoding="utf-8")
    if 'name="app_name_full"' in s or 'name="app_name"' in s:
        s = re.sub(r'(<string name="app_name_full"[^>]*>).*?(</string>)', r'\1MPC Umbrella\2', s)
        s = re.sub(r'(<string name="app_name"[^>]*>).*?(</string>)', r'\1MPC Umbrella\2', s)
        strings_xml.write_text(s, encoding="utf-8")

# ==============================================================================
# 4. Eliminate ALL orange VLC cones & replace with custom MPC Umbrella icon
# ==============================================================================
def make_mpc_umbrella_png(size=192):
    w = h = size
    rows = []
    cx, cy = w * 0.5, h * 0.5
    for y in range(h):
        row = bytearray([0])
        for x in range(w):
            nx = (x - cx) / (w * 0.5)
            ny = (y - cy) / (h * 0.5)
            sq = (abs(nx) ** 4.5 + abs(ny) ** 4.5) ** (1.0 / 4.5)
            if sq > 0.94:
                row.extend((0, 0, 0, 0))
                continue
            if sq > 0.88:
                r, g, b, a = 51, 153, 255, 255
            else:
                r, g, b, a = 30, 30, 36, 255
            ux, uy = nx, ny - 0.06
            dist_u = math.hypot(ux, uy)
            if uy <= 0.0 and dist_u <= 0.64:
                in_cutout = any(math.hypot(nx - scx, ny - 0.08) < 0.14 for scx in (-0.42, 0.0, 0.42))
                if not in_cutout:
                    r = int(38 + (1.0 - dist_u) * 35)
                    g = int(130 + (1.0 - dist_u) * 55)
                    b = 255
                    a = 255
            if abs(nx) < 0.045 and -0.64 <= ny <= 0.48:
                if ny < -0.56 or ny > -0.02:
                    r, g, b, a = 241, 245, 249, 255
            hx, hy = nx - 0.12, ny - 0.48
            hd = math.hypot(hx, hy)
            if hy >= 0.0 and 0.08 <= hd <= 0.165:
                r, g, b, a = 241, 245, 249, 255
            if -0.14 <= nx <= 0.18 and -0.44 <= ny <= -0.16:
                t = (nx + 0.14) / 0.32
                half_h = 0.14 * (1.0 - t)
                if abs(ny + 0.30) <= half_h:
                    r, g, b, a = 255, 255, 255, 255
            row.extend((r, g, b, a))
        rows.append(bytes(row))
    raw = b"".join(rows)
    def chunk(ctype, data):
        c = ctype + data
        return struct.pack(">I", len(data)) + c + struct.pack(">I", zlib.crc32(c) & 0xFFFFFFFF)
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")

MPC_VECTOR_ICON = """<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <path
        android:fillColor="#1E1E24"
        android:pathData="M18,12 L90,12 Q96,12 96,18 L96,90 Q96,96 90,96 L18,96 Q12,96 12,90 L12,18 Q12,12 18,12 Z" />
    <path
        android:fillColor="#3399FF"
        android:pathData="M54,22 C33,22 20,37 19,54 Q28,47 36,54 Q45,47 54,54 Q63,47 72,54 Q80,47 89,54 C88,37 75,22 54,22 Z" />
    <path
        android:fillColor="#F8FAFC"
        android:pathData="M48,33 L62,41 L48,49 Z" />
    <path
        android:fillColor="#F1F5F9"
        android:pathData="M52,18 L56,18 L56,23 L52,23 Z M52,51 L56,51 L56,79 C56,84 60,88 65,88 C70,88 73,84 73,79 L69,79 C69,82 67,84 65,84 C62,84 60,82 60,79 L60,51 Z" />
</vector>
"""

MPC_FG_VECTOR = """<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <path
        android:fillColor="#3399FF"
        android:pathData="M54,26 C36,26 24,39 23,55 Q31,49 38,55 Q46,49 54,55 Q62,49 70,55 Q77,49 85,55 C84,39 72,26 54,26 Z" />
    <path
        android:fillColor="#FFFFFF"
        android:pathData="M48,36 L61,43 L48,50 Z" />
    <path
        android:fillColor="#F1F5F9"
        android:pathData="M52,22 L56,22 L56,27 L52,27 Z M52,52 L56,52 L56,77 C56,82 60,86 65,86 C70,86 73,82 73,77 L69,77 C69,80 67,82 65,82 C62,82 60,80 60,77 L60,52 Z" />
</vector>
"""

MPC_BG_VECTOR = """<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <path
        android:fillColor="#1E1E24"
        android:pathData="M0,0 L108,0 L108,108 L0,108 Z" />
</vector>
"""

MPC_MONO_ICON = """<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#FFFFFF"
        android:pathData="M12,3 C7,3 3.5,6.8 3,12 Q5.5,10 7.5,12 Q9.8,10 12,12 Q14.2,10 16.5,12 Q18.5,10 21,12 C20.5,6.8 17,3 12,3 Z M11,12 L13,12 L13,18.2 C13,19.4 13.8,20 14.8,20 C15.8,20 16.5,19.4 16.5,18.2 L18.2,18.2 C18.2,20.3 16.8,21.8 14.8,21.8 C12.8,21.8 11,20.3 11,18.2 Z" />
</vector>
"""

png_cache = {}
def get_png(sz):
    if sz not in png_cache:
        png_cache[sz] = make_mpc_umbrella_png(sz)
    return png_cache[sz]

ICON_STEM_RE = re.compile(r"^(icon|ic_launcher.*|ic_icon.*|ic_cone.*|ic_vlc.*|ic_notif_vlc.*|cone.*)$", re.IGNORECASE)
replaced_icons = 0

for res_file in list(pathlib.Path("application").rglob("*")):
    if not res_file.is_file():
        continue
    parent_name = res_file.parent.name
    if not (parent_name.startswith("drawable") or parent_name.startswith("mipmap")):
        continue
    stem = res_file.stem
    ext = res_file.suffix.lower()
    if not ICON_STEM_RE.match(stem):
        continue

    if ext in (".png", ".webp"):
        sz = 192
        if "mdpi" in parent_name: sz = 48
        elif "hdpi" in parent_name and "xhdpi" not in parent_name: sz = 72
        elif "xhdpi" in parent_name and "xxhdpi" not in parent_name: sz = 96
        elif "xxhdpi" in parent_name and "xxxhdpi" not in parent_name: sz = 144
        target = res_file.with_suffix(".png")
        if ext == ".webp":
            res_file.unlink()
        target.write_bytes(get_png(sz))
        replaced_icons += 1
    elif ext == ".xml":
        txt = res_file.read_text(encoding="utf-8", errors="ignore")
        if "<adaptive-icon" in txt:
            continue
        if "foreground" in stem.lower():
            res_file.write_text(MPC_FG_VECTOR, encoding="utf-8")
        elif "background" in stem.lower():
            res_file.write_text(MPC_BG_VECTOR, encoding="utf-8")
        elif "notif" in stem.lower() or "mono" in stem.lower() or "small" in stem.lower():
            res_file.write_text(MPC_MONO_ICON, encoding="utf-8")
        else:
            res_file.write_text(MPC_VECTOR_ICON, encoding="utf-8")
        replaced_icons += 1

print(f"Replaced {replaced_icons} VLC cone/launcher icon assets with MPC Umbrella branding")

mpc_colors = {
    "orange500": "#3399FF",
    "orange600": "#2680EB",
    "orange700": "#1F6FD0",
    "orange800": "#1A5FB4",
    "orange400": "#55AAFF",
    "orange300": "#77BBFF",
    "orange200": "#99CCFF",
    "orange100": "#CCE5FF",
    "orange50":  "#E6F2FF",
    "orange500transparent": "#803399FF",
    "grey900": "#1E1E1E",
    "grey850": "#252526",
    "grey800": "#2D2D30",
    "black": "#141414",
}

ORANGE_HEX_RE = re.compile(
    r"#([0-9a-fA-F]{2})?(ff8800|f48b00|ff6f00|ff7500|ff8f00|ff9800|fb8c00|f57c00|ef6c00|e65100|ffa726|ffab00|ff6d00|ff9100|ff7043|ff5722|f4511e|ff610a|e85e00)",
    re.IGNORECASE,
)

for xml_file in pathlib.Path("application").rglob("*.xml"):
    if not any(p.startswith(("values", "drawable", "color")) for p in xml_file.parts):
        continue
    c = xml_file.read_text(encoding="utf-8", errors="ignore")
    orig = c
    if xml_file.name == "colors.xml":
        for name, hex_val in mpc_colors.items():
            c = re.sub(rf'(<color name="{name}"[^>]*>).*?(</color>)', rf'\1{hex_val}\2', c)
    c = ORANGE_HEX_RE.sub(lambda m: f"#{m.group(1) or ''}3399FF", c)
    if c != orig:
        xml_file.write_text(c, encoding="utf-8")

# ==============================================================================
# 5. Create RawCraft / MemCraft Seasonal Theme Engine (MpcThemeManager.kt)
# ==============================================================================
video_dir = pathlib.Path("application/vlc-android/src/org/videolan/vlc/gui/video")

theme_mgr_file = video_dir / "MpcThemeManager.kt"
theme_mgr_file.write_text(r"""package org.videolan.vlc.gui.video

import android.app.Activity
import android.app.Application
import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsetsController
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.SeekBar
import android.widget.TextView
import java.util.concurrent.atomic.AtomicBoolean

enum class MpcSeason(val title: String) {
    MPC_CLASSIC("MPC Classic"),
    SNOW("Snow"),
    SPRING("Spring"),
    SUMMER("Summer"),
    AUTUMN("Autumn"),
    SAKURA("Sakura"),
    AURORA("Aurora")
}

data class MpcPalette(
    val windowBg: Int,
    val panelBg: Int,
    val cardBg: Int,
    val widgetBg: Int,
    val borderStroke: Int,
    val accent: Int,
    val accentInk: Int,
    val textPrimary: Int,
    val textMuted: Int,
    val statusReady: Int,
    val statusBusy: Int,
    val statusStop: Int,
    val isLight: Boolean
)

object MpcThemeManager {
    private const val PREFS_NAME = "mpc_umbrella_theme_prefs"
    private const val KEY_SEASON = "season"
    private const val KEY_LIGHT = "light_mode"
    private const val TAG_THEME_PILL = "mpc_umbrella_theme_pill"
    private const val TAG_THEME_MODAL = "mpc_umbrella_theme_modal"

    private val installed = AtomicBoolean(false)

    fun install(app: Application) {
        if (!installed.compareAndSet(false, true)) return
        app.registerActivityLifecycleCallbacks(object : Application.ActivityLifecycleCallbacks {
            override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {
                activity.window?.decorView?.post { applyToActivity(activity) }
            }
            override fun onActivityResumed(activity: Activity) {
                activity.window?.decorView?.post { applyToActivity(activity) }
            }
            override fun onActivityStarted(activity: Activity) {}
            override fun onActivityPaused(activity: Activity) {}
            override fun onActivityStopped(activity: Activity) {}
            override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
            override fun onActivityDestroyed(activity: Activity) {}
        })
    }

    fun getSeason(ctx: Context): MpcSeason {
        val raw = ctx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getString(KEY_SEASON, MpcSeason.MPC_CLASSIC.name)
        return runCatching { MpcSeason.valueOf(raw ?: MpcSeason.MPC_CLASSIC.name) }
            .getOrDefault(MpcSeason.MPC_CLASSIC)
    }

    fun isLightMode(ctx: Context): Boolean {
        return ctx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getBoolean(KEY_LIGHT, false)
    }

    fun setTheme(ctx: Context, season: MpcSeason, light: Boolean) {
        ctx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_SEASON, season.name)
            .putBoolean(KEY_LIGHT, light)
            .apply()
    }

    fun getPalette(ctx: Context): MpcPalette = paletteFor(getSeason(ctx), isLightMode(ctx))

    fun paletteFor(season: MpcSeason, light: Boolean): MpcPalette {
        val ready = if (light) Color.parseColor("#16A34A") else Color.parseColor("#22C55E")
        val busy = if (light) Color.parseColor("#D97706") else Color.parseColor("#FACC15")
        val stop = if (light) Color.parseColor("#DC2626") else Color.parseColor("#EF4444")
        return if (!light) {
            when (season) {
                MpcSeason.MPC_CLASSIC -> MpcPalette(
                    windowBg = Color.parseColor("#141518"),
                    panelBg = Color.parseColor("#1E2026"),
                    cardBg = Color.parseColor("#252830"),
                    widgetBg = Color.parseColor("#2E323C"),
                    borderStroke = Color.parseColor("#3E4656"),
                    accent = Color.parseColor("#3399FF"),
                    accentInk = Color.WHITE,
                    textPrimary = Color.parseColor("#F1F5F9"),
                    textMuted = Color.parseColor("#94A3B8"),
                    statusReady = ready, statusBusy = busy, statusStop = stop, isLight = false
                )
                MpcSeason.SNOW -> MpcPalette(
                    windowBg = Color.parseColor("#111722"),
                    panelBg = Color.parseColor("#172030"),
                    cardBg = Color.parseColor("#1E293B"),
                    widgetBg = Color.parseColor("#273549"),
                    borderStroke = Color.parseColor("#3B526E"),
                    accent = Color.parseColor("#38BDF8"),
                    accentInk = Color.parseColor("#082032"),
                    textPrimary = Color.parseColor("#F0F9FF"),
                    textMuted = Color.parseColor("#94A3B8"),
                    statusReady = ready, statusBusy = busy, statusStop = stop, isLight = false
                )
                MpcSeason.SPRING -> MpcPalette(
                    windowBg = Color.parseColor("#0F1A17"),
                    panelBg = Color.parseColor("#152420"),
                    cardBg = Color.parseColor("#1C2F2A"),
                    widgetBg = Color.parseColor("#233B34"),
                    borderStroke = Color.parseColor("#2F5A4D"),
                    accent = Color.parseColor("#10B981"),
                    accentInk = Color.parseColor("#052016"),
                    textPrimary = Color.parseColor("#ECFDF5"),
                    textMuted = Color.parseColor("#94B8AB"),
                    statusReady = ready, statusBusy = busy, statusStop = stop, isLight = false
                )
                MpcSeason.SUMMER -> MpcPalette(
                    windowBg = Color.parseColor("#1A1610"),
                    panelBg = Color.parseColor("#241F16"),
                    cardBg = Color.parseColor("#2E271C"),
                    widgetBg = Color.parseColor("#3A3122"),
                    borderStroke = Color.parseColor("#614F30"),
                    accent = Color.parseColor("#F59E0B"),
                    accentInk = Color.parseColor("#1C1404"),
                    textPrimary = Color.parseColor("#FFFBEB"),
                    textMuted = Color.parseColor("#C4B395"),
                    statusReady = ready, statusBusy = busy, statusStop = stop, isLight = false
                )
                MpcSeason.AUTUMN -> MpcPalette(
                    windowBg = Color.parseColor("#1B1310"),
                    panelBg = Color.parseColor("#261B16"),
                    cardBg = Color.parseColor("#31221C"),
                    widgetBg = Color.parseColor("#3F2B23"),
                    borderStroke = Color.parseColor("#6B4232"),
                    accent = Color.parseColor("#EA580C"),
                    accentInk = Color.WHITE,
                    textPrimary = Color.parseColor("#FFF7ED"),
                    textMuted = Color.parseColor("#C7A899"),
                    statusReady = ready, statusBusy = busy, statusStop = stop, isLight = false
                )
                MpcSeason.SAKURA -> MpcPalette(
                    windowBg = Color.parseColor("#1C131A"),
                    panelBg = Color.parseColor("#261A24"),
                    cardBg = Color.parseColor("#32222F"),
                    widgetBg = Color.parseColor("#402B3C"),
                    borderStroke = Color.parseColor("#6E4163"),
                    accent = Color.parseColor("#F472B6"),
                    accentInk = Color.parseColor("#240817"),
                    textPrimary = Color.parseColor("#FDF2F8"),
                    textMuted = Color.parseColor("#C9A5BA"),
                    statusReady = ready, statusBusy = busy, statusStop = stop, isLight = false
                )
                MpcSeason.AURORA -> MpcPalette(
                    windowBg = Color.parseColor("#121122"),
                    panelBg = Color.parseColor("#1A1830"),
                    cardBg = Color.parseColor("#232040"),
                    widgetBg = Color.parseColor("#2D2952"),
                    borderStroke = Color.parseColor("#52468C"),
                    accent = Color.parseColor("#A855F7"),
                    accentInk = Color.WHITE,
                    textPrimary = Color.parseColor("#F5F3FF"),
                    textMuted = Color.parseColor("#ACA4CC"),
                    statusReady = ready, statusBusy = busy, statusStop = stop, isLight = false
                )
            }
        } else {
            when (season) {
                MpcSeason.MPC_CLASSIC -> MpcPalette(
                    windowBg = Color.parseColor("#EEF2F6"),
                    panelBg = Color.parseColor("#F8FAFC"),
                    cardBg = Color.parseColor("#FFFFFF"),
                    widgetBg = Color.parseColor("#E2E8F0"),
                    borderStroke = Color.parseColor("#94A3B8"),
                    accent = Color.parseColor("#1D70D8"),
                    accentInk = Color.WHITE,
                    textPrimary = Color.parseColor("#0F172A"),
                    textMuted = Color.parseColor("#475569"),
                    statusReady = ready, statusBusy = busy, statusStop = stop, isLight = true
                )
                MpcSeason.SNOW -> MpcPalette(
                    windowBg = Color.parseColor("#EDF6FC"),
                    panelBg = Color.parseColor("#F5FAFF"),
                    cardBg = Color.parseColor("#FFFFFF"),
                    widgetBg = Color.parseColor("#DCEEFB"),
                    borderStroke = Color.parseColor("#7DD3FC"),
                    accent = Color.parseColor("#0284C7"),
                    accentInk = Color.WHITE,
                    textPrimary = Color.parseColor("#0C2438"),
                    textMuted = Color.parseColor("#47627A"),
                    statusReady = ready, statusBusy = busy, statusStop = stop, isLight = true
                )
                MpcSeason.SPRING -> MpcPalette(
                    windowBg = Color.parseColor("#ECFDF5"),
                    panelBg = Color.parseColor("#F4FEF9"),
                    cardBg = Color.parseColor("#FFFFFF"),
                    widgetBg = Color.parseColor("#D1FAE5"),
                    borderStroke = Color.parseColor("#6EE7B7"),
                    accent = Color.parseColor("#059669"),
                    accentInk = Color.WHITE,
                    textPrimary = Color.parseColor("#063325"),
                    textMuted = Color.parseColor("#3B6959"),
                    statusReady = ready, statusBusy = busy, statusStop = stop, isLight = true
                )
                MpcSeason.SUMMER -> MpcPalette(
                    windowBg = Color.parseColor("#FEF9EC"),
                    panelBg = Color.parseColor("#FFFDF5"),
                    cardBg = Color.parseColor("#FFFFFF"),
                    widgetBg = Color.parseColor("#FDE68A"),
                    borderStroke = Color.parseColor("#FBBF24"),
                    accent = Color.parseColor("#D97706"),
                    accentInk = Color.WHITE,
                    textPrimary = Color.parseColor("#332104"),
                    textMuted = Color.parseColor("#755A2A"),
                    statusReady = ready, statusBusy = busy, statusStop = stop, isLight = true
                )
                MpcSeason.AUTUMN -> MpcPalette(
                    windowBg = Color.parseColor("#FDF3EC"),
                    panelBg = Color.parseColor("#FFF9F5"),
                    cardBg = Color.parseColor("#FFFFFF"),
                    widgetBg = Color.parseColor("#FED7AA"),
                    borderStroke = Color.parseColor("#FB923C"),
                    accent = Color.parseColor("#C2410C"),
                    accentInk = Color.WHITE,
                    textPrimary = Color.parseColor("#361508"),
                    textMuted = Color.parseColor("#7A4A35"),
                    statusReady = ready, statusBusy = busy, statusStop = stop, isLight = true
                )
                MpcSeason.SAKURA -> MpcPalette(
                    windowBg = Color.parseColor("#FDF2F8"),
                    panelBg = Color.parseColor("#FFF7FB"),
                    cardBg = Color.parseColor("#FFFFFF"),
                    widgetBg = Color.parseColor("#FCE7F3"),
                    borderStroke = Color.parseColor("#F9A8D4"),
                    accent = Color.parseColor("#DB2777"),
                    accentInk = Color.WHITE,
                    textPrimary = Color.parseColor("#3B0A22"),
                    textMuted = Color.parseColor("#7D4260"),
                    statusReady = ready, statusBusy = busy, statusStop = stop, isLight = true
                )
                MpcSeason.AURORA -> MpcPalette(
                    windowBg = Color.parseColor("#F3F0FF"),
                    panelBg = Color.parseColor("#FAF8FF"),
                    cardBg = Color.parseColor("#FFFFFF"),
                    widgetBg = Color.parseColor("#E9D5FF"),
                    borderStroke = Color.parseColor("#C084FC"),
                    accent = Color.parseColor("#7C3AED"),
                    accentInk = Color.WHITE,
                    textPrimary = Color.parseColor("#210B42"),
                    textMuted = Color.parseColor("#5B4480"),
                    statusReady = ready, statusBusy = busy, statusStop = stop, isLight = true
                )
            }
        }
    }

    fun applyToActivity(activity: Activity) {
        if (activity.isFinishing || activity.isDestroyed) return
        val isPlayer = activity.javaClass.simpleName.contains("VideoPlayer")
        if (isPlayer) return

        val pal = getPalette(activity)
        try {
            @Suppress("DEPRECATION")
            activity.window.statusBarColor = pal.panelBg
            @Suppress("DEPRECATION")
            activity.window.navigationBarColor = pal.panelBg
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val flags = if (pal.isLight) {
                    WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
                } else 0
                activity.window.insetsController?.setSystemBarsAppearance(
                    flags,
                    WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
                )
            }
        } catch (_: Throwable) {}

        val content = activity.findViewById<ViewGroup>(android.R.id.content) ?: return
        content.setBackgroundColor(pal.windowBg)
        if (content.childCount > 0) {
            styleTree(content.getChildAt(0), pal)
        }
        ensureLibraryThemePill(activity, content, pal)
    }

    private fun styleTree(view: View, pal: MpcPalette) {
        val tagStr = view.tag as? String
        if (tagStr == TAG_THEME_PILL || tagStr == TAG_THEME_MODAL) return

        val cls = view.javaClass.simpleName
        when {
            cls.contains("AppBarLayout") || cls == "Toolbar" || cls == "MaterialToolbar" -> {
                view.setBackgroundColor(pal.panelBg)
            }
            cls.contains("BottomNavigationView") || cls.contains("NavigationBarView") -> {
                view.setBackgroundColor(pal.panelBg)
            }
            cls.contains("FloatingActionButton") -> {
                view.backgroundTintList = ColorStateList.valueOf(pal.accent)
            }
            cls.contains("CardView") -> {
                view.background = GradientDrawable().apply {
                    setColor(pal.cardBg)
                    setStroke(2, pal.borderStroke)
                    cornerRadius = 18f
                }
            }
            cls.contains("DrawerLayout") || cls.contains("CoordinatorLayout") || cls.contains("RecyclerView") -> {
                view.setBackgroundColor(pal.windowBg)
            }
            view is SeekBar -> {
                view.progressTintList = ColorStateList.valueOf(pal.accent)
                view.thumbTintList = ColorStateList.valueOf(pal.accent)
            }
            view is TextView && view !is Button -> {
                val cur = view.currentTextColor
                val alpha = Color.alpha(cur)
                if (alpha > 80) {
                    val lum = (0.299 * Color.red(cur) + 0.587 * Color.green(cur) + 0.114 * Color.blue(cur))
                    if (pal.isLight && lum > 160) {
                        view.setTextColor(pal.textPrimary)
                    } else if (!pal.isLight && lum < 90) {
                        view.setTextColor(pal.textPrimary)
                    }
                }
            }
        }

        if (view is ViewGroup) {
            for (i in 0 until view.childCount) {
                styleTree(view.getChildAt(i), pal)
            }
        }
    }

    private fun ensureLibraryThemePill(activity: Activity, content: ViewGroup, pal: MpcPalette) {
        val existing = content.findViewWithTag<View>(TAG_THEME_PILL)
        if (existing is Button) {
            styleThemePill(existing, pal, getSeason(activity))
            return
        }
        val pill = Button(activity).apply {
            tag = TAG_THEME_PILL
            textSize = 11f
            isAllCaps = false
            setPadding(24, 8, 24, 8)
            minHeight = 0
            minimumHeight = 0
            minWidth = 0
            minimumWidth = 0
            elevation = 12f
            setOnClickListener { openThemeDialog(activity) }
        }
        styleThemePill(pill, pal, getSeason(activity))
        val lp = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.WRAP_CONTENT,
            FrameLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            gravity = Gravity.BOTTOM or Gravity.START
            marginStart = 24
            bottomMargin = 168
        }
        content.addView(pill, lp)
    }

    private fun styleThemePill(btn: Button, pal: MpcPalette, season: MpcSeason) {
        val modeTag = if (pal.isLight) "Light" else "Dark"
        btn.text = "Theme: ${season.title} ($modeTag)"
        btn.setTextColor(pal.textPrimary)
        btn.background = GradientDrawable().apply {
            setColor(pal.cardBg)
            setStroke(3, pal.accent)
            cornerRadius = 24f
        }
    }

    fun openThemeDialog(activity: Activity, onThemeChanged: (() -> Unit)? = null) {
        val content = activity.findViewById<ViewGroup>(android.R.id.content) ?: return
        content.findViewWithTag<View>(TAG_THEME_MODAL)?.let { content.removeView(it) }

        val pal = getPalette(activity)
        val curSeason = getSeason(activity)
        val curLight = isLightMode(activity)

        val backdrop = FrameLayout(activity).apply {
            tag = TAG_THEME_MODAL
            setBackgroundColor(Color.parseColor("#99000000"))
            isClickable = true
            setOnClickListener { content.removeView(this) }
        }

        val card = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(34, 26, 34, 26)
            isClickable = true
            background = GradientDrawable().apply {
                setColor(pal.panelBg)
                setStroke(3, pal.accent)
                cornerRadius = 22f
            }
        }

        val title = TextView(activity).apply {
            text = "MPC Umbrella - Layout & Colors"
            textSize = 16f
            setTextColor(pal.accent)
            setPadding(0, 0, 0, 10)
        }
        card.addView(title)

        val modeLabel = TextView(activity).apply {
            text = "Appearance Mode"
            textSize = 12f
            setTextColor(pal.textMuted)
            setPadding(0, 2, 0, 6)
        }
        card.addView(modeLabel)

        val modeRow = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(0, 0, 0, 14)
        }

        fun makeModePill(label: String, targetLight: Boolean): Button {
            val active = (curLight == targetLight)
            return Button(activity).apply {
                text = if (active) "$label [ON]" else label
                textSize = 12f
                isAllCaps = false
                setTextColor(if (active) pal.accentInk else pal.textPrimary)
                background = GradientDrawable().apply {
                    setColor(if (active) pal.accent else pal.widgetBg)
                    setStroke(2, if (active) pal.accent else pal.borderStroke)
                    cornerRadius = 14f
                }
                layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                    marginEnd = 10
                }
                setOnClickListener {
                    setTheme(activity, curSeason, targetLight)
                    applyToActivity(activity)
                    onThemeChanged?.invoke()
                    content.removeView(backdrop)
                    openThemeDialog(activity, onThemeChanged)
                }
            }
        }

        modeRow.addView(makeModePill("Dark Mode", false))
        modeRow.addView(makeModePill("Light Mode", true))
        card.addView(modeRow)

        val seasonLabel = TextView(activity).apply {
            text = "Seasonal Palettes (RawCraft / MemCraft)"
            textSize = 12f
            setTextColor(pal.textMuted)
            setPadding(0, 2, 0, 8)
        }
        card.addView(seasonLabel)

        val scroll = ScrollView(activity)
        val grid = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
        }

        for (s in MpcSeason.values()) {
            val sPal = paletteFor(s, curLight)
            val active = (s == curSeason)
            val rowBtn = Button(activity).apply {
                text = if (active) "[ACTIVE] ${s.title}" else s.title
                textSize = 13f
                isAllCaps = false
                gravity = Gravity.START or Gravity.CENTER_VERTICAL
                setPadding(26, 14, 26, 14)
                setTextColor(if (active) sPal.accentInk else sPal.textPrimary)
                background = GradientDrawable().apply {
                    setColor(if (active) sPal.accent else sPal.cardBg)
                    setStroke(3, sPal.accent)
                    cornerRadius = 14f
                }
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.MATCH_PARENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                ).apply { bottomMargin = 8 }
                setOnClickListener {
                    setTheme(activity, s, curLight)
                    applyToActivity(activity)
                    onThemeChanged?.invoke()
                    content.removeView(backdrop)
                    openThemeDialog(activity, onThemeChanged)
                }
            }
            grid.addView(rowBtn)
        }
        scroll.addView(grid)

        val maxScrollH = (activity.resources.displayMetrics.heightPixels * 0.42f).toInt().coerceIn(220, 520)
        card.addView(scroll, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, maxScrollH))

        val closeBtn = Button(activity).apply {
            text = "Done"
            textSize = 13f
            isAllCaps = false
            setTextColor(pal.accentInk)
            background = GradientDrawable().apply {
                setColor(pal.accent)
                cornerRadius = 14f
            }
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT
            ).apply { topMargin = 12 }
            setOnClickListener { content.removeView(backdrop) }
        }
        card.addView(closeBtn)

        val cardW = (activity.resources.displayMetrics.widthPixels * 0.56f).toInt().coerceIn(540, 780)
        backdrop.addView(
            card,
            FrameLayout.LayoutParams(cardW, FrameLayout.LayoutParams.WRAP_CONTENT).apply {
                gravity = Gravity.CENTER
            }
        )
        content.addView(
            backdrop,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT
            )
        )
    }
}
""", encoding="utf-8")

# ==============================================================================
# 6. Create Live GPU White Balance + 1-Tap Presets + Exposure/Contrast/Saturation
#    with Auto-Hiding HUD Sync (MpcWhiteBalanceController.kt)
# ==============================================================================
wb_file = video_dir / "MpcWhiteBalanceController.kt"
wb_file.write_text(r"""package org.videolan.vlc.gui.video

import android.app.Activity
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Paint
import android.graphics.RenderEffect
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.TextureView
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.SeekBar
import android.widget.TextView
import java.util.Locale
import kotlin.math.ln
import kotlin.math.pow

data class MpcColorPreset(
    val id: String,
    val label: String,
    val kelvin: Int,
    val tint: Int,
    val exposureStep: Int,   // -20..+20 (0.05 EV per step -> -1.00..+1.00 EV)
    val contrastPct: Int,    // 50..175 (100 = 1.00x)
    val saturationPct: Int   // 0..200 (100 = 1.00x)
)

class MpcWhiteBalanceController(
    private val activity: Activity,
    private val videoContainer: ViewGroup
) {
    private val presets = listOf(
        MpcColorPreset("neutral", "Neutral", 6500,  0,  0, 100, 100),
        MpcColorPreset("cinema",  "Cinema",  5800,  3,  0, 112, 108),
        MpcColorPreset("vivid",   "Vivid",   6500,  0,  2, 114, 128),
        MpcColorPreset("night",   "Night",   4600,  0, -2, 104,  90),
        MpcColorPreset("crisp",   "Crisp",   7600, -2,  1, 110, 106),
        MpcColorPreset("bw",      "B&W",     6500,  0,  1, 118,   0)
    )

    private var kelvin: Int = 6500
    private var tint: Int = 0
    private var exposureStep: Int = 0
    private var contrastPct: Int = 100
    private var saturationPct: Int = 100
    private var activePresetId: String? = "neutral"
    private var bypassed: Boolean = false
    private var suppressSeekCallbacks: Boolean = false

    private var panelOpen: Boolean = false
    private var panelContainer: FrameLayout? = null
    private var triggerBtn: Button? = null
    private var statusBadge: TextView? = null
    private var rootOverlayRef: ViewGroup? = null

    private val handler = Handler(Looper.getMainLooper())
    private var hudWatcherRunning = false
    private var suppressUntilHudCycle = false

    private val hudPollRunnable = object : Runnable {
        override fun run() {
            if (!hudWatcherRunning || activity.isFinishing || activity.isDestroyed) return
            val hudNow = isVlcHudVisible()
            if (!hudNow) {
                suppressUntilHudCycle = false
            }
            val btn = triggerBtn
            if (btn != null) {
                val shouldShowBtn = hudNow && !panelOpen && !suppressUntilHudCycle
                val targetVis = if (shouldShowBtn) View.VISIBLE else View.GONE
                if (btn.visibility != targetVis) {
                    btn.visibility = targetVis
                }
            }
            if (!bypassed && isGradeModified() && findTextureView(videoContainer) != null) {
                applyColorGrade(silent = true)
            }
            handler.postDelayed(this, 140L)
        }
    }

    private fun isGradeModified(): Boolean {
        return kelvin != 6500 || tint != 0 || exposureStep != 0 || contrastPct != 100 || saturationPct != 100
    }

    fun attachOverlayButton(rootOverlay: ViewGroup) {
        MpcThemeManager.install(activity.application)
        rootOverlayRef = rootOverlay
        if (triggerBtn != null) return

        val btn = Button(activity).apply {
            text = "WB"
            textSize = 12f
            isAllCaps = false
            visibility = View.GONE
            minHeight = 0
            minimumHeight = 0
            minWidth = 0
            minimumWidth = 0
            setPadding(26, 10, 26, 10)
            setOnClickListener { openPanel(rootOverlay) }
        }
        styleTriggerButton(btn)

        val lp = FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.WRAP_CONTENT,
            FrameLayout.LayoutParams.WRAP_CONTENT
        ).apply {
            gravity = Gravity.TOP or Gravity.END
            topMargin = 136
            marginEnd = 28
        }
        rootOverlay.addView(btn, lp)
        triggerBtn = btn

        videoContainer.addOnAttachStateChangeListener(object : View.OnAttachStateChangeListener {
            override fun onViewAttachedToWindow(v: View) {
                startHudWatcher()
            }
            override fun onViewDetachedFromWindow(v: View) {
                stopHudWatcher()
            }
        })
        startHudWatcher()
    }

    private fun startHudWatcher() {
        if (hudWatcherRunning) return
        hudWatcherRunning = true
        handler.postDelayed(hudPollRunnable, 200L)
    }

    private fun stopHudWatcher() {
        hudWatcherRunning = false
        handler.removeCallbacks(hudPollRunnable)
    }

    private fun isVlcHudVisible(): Boolean {
        val pkg = activity.packageName
        val candidateNames = arrayOf(
            "player_overlay_play",
            "player_overlay_seekbar",
            "player_overlay_title",
            "player_overlay_header",
            "player_overlay_time",
            "player_overlay_length"
        )
        for (name in candidateNames) {
            val id = activity.resources.getIdentifier(name, "id", pkg)
            if (id != 0) {
                val v = activity.findViewById<View>(id)
                if (v != null && v.isShown && v.alpha > 0.08f) {
                    return true
                }
            }
        }
        return false
    }

    private fun styleTriggerButton(btn: Button) {
        val pal = MpcThemeManager.getPalette(activity)
        val activeGrade = isGradeModified() && !bypassed
        val presetName = presets.firstOrNull { it.id == activePresetId }?.label
        btn.text = when {
            bypassed && isGradeModified() -> "WB [OFF]"
            activeGrade && presetName != null && activePresetId != "neutral" -> "WB: $presetName"
            activeGrade -> "WB ${kelvin}K"
            else -> "WB"
        }
        btn.setTextColor(if (activeGrade) pal.accentInk else pal.textPrimary)
        btn.background = GradientDrawable().apply {
            setColor(
                if (activeGrade) pal.accent
                else Color.argb(215, Color.red(pal.panelBg), Color.green(pal.panelBg), Color.blue(pal.panelBg))
            )
            setStroke(3, pal.accent)
            cornerRadius = 18f
        }
    }

    private fun formatEv(step: Int): String {
        val ev = step * 0.05f
        return String.format(Locale.US, "%+.2f EV", ev)
    }

    private fun formatRatio(pct: Int): String {
        return String.format(Locale.US, "%.2fx", pct / 100f)
    }

    private fun openPanel(rootOverlay: ViewGroup) {
        panelOpen = true
        triggerBtn?.visibility = View.GONE
        panelContainer?.let { rootOverlay.removeView(it) }

        val pal = MpcThemeManager.getPalette(activity)

        val wrapper = FrameLayout(activity).apply {
            isClickable = true
            setOnClickListener { closePanel() }
        }

        val panel = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            isClickable = true
            setPadding(28, 20, 28, 20)
            background = GradientDrawable().apply {
                setColor(Color.argb(238, Color.red(pal.panelBg), Color.green(pal.panelBg), Color.blue(pal.panelBg)))
                setStroke(3, pal.accent)
                cornerRadius = 18f
            }
        }

        val title = TextView(activity).apply {
            text = "MPC Umbrella - Live WB & Color"
            setTextColor(pal.accent)
            textSize = 14f
        }
        panel.addView(title)

        val badge = TextView(activity).apply {
            textSize = 11f
            setPadding(0, 2, 0, 8)
        }
        statusBadge = badge
        updateStatusBadge()
        panel.addView(badge)

        // 1-Tap Look Presets Row (HorizontalScrollView so all 6 pills stay crisp)
        val presetScroll = HorizontalScrollView(activity).apply {
            isHorizontalScrollBarEnabled = false
            setPadding(0, 2, 0, 10)
        }
        val presetRow = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
        }
        val presetButtons = mutableMapOf<String, Button>()

        fun refreshPresetPills() {
            for (p in presets) {
                val b = presetButtons[p.id] ?: continue
                val active = (activePresetId == p.id && !bypassed)
                b.setTextColor(if (active) pal.accentInk else pal.textPrimary)
                b.background = GradientDrawable().apply {
                    setColor(if (active) pal.accent else pal.widgetBg)
                    setStroke(2, if (active) pal.accent else pal.borderStroke)
                    cornerRadius = 14f
                }
            }
        }

        // Slider views declared ahead so 1-tap presets & Reset can sync them cleanly
        lateinit var kelvinLabel: TextView
        lateinit var kelvinSeek: SeekBar
        lateinit var tintLabel: TextView
        lateinit var tintSeek: SeekBar
        lateinit var expLabel: TextView
        lateinit var expSeek: SeekBar
        lateinit var conLabel: TextView
        lateinit var conSeek: SeekBar
        lateinit var satLabel: TextView
        lateinit var satSeek: SeekBar
        lateinit var bypassBtn: Button

        fun styleBypassBtn() {
            bypassBtn.text = if (bypassed) "Bypass [ON]" else "Bypass"
            bypassBtn.setTextColor(if (bypassed) Color.parseColor("#14181E") else pal.textPrimary)
            bypassBtn.background = GradientDrawable().apply {
                setColor(if (bypassed) pal.statusBusy else pal.widgetBg)
                setStroke(2, if (bypassed) pal.statusBusy else pal.borderStroke)
                cornerRadius = 12f
            }
        }

        fun syncSlidersFromState() {
            suppressSeekCallbacks = true
            kelvinSeek.progress = (kelvin - 2000).coerceIn(0, 10000)
            kelvinLabel.text = "Temperature: ${kelvin}K"
            tintSeek.progress = (tint + 50).coerceIn(0, 100)
            tintLabel.text = "Tint (G / M): $tint"
            expSeek.progress = (exposureStep + 20).coerceIn(0, 40)
            expLabel.text = "Exposure: ${formatEv(exposureStep)}"
            conSeek.progress = (contrastPct - 50).coerceIn(0, 125)
            conLabel.text = "Contrast: ${formatRatio(contrastPct)}"
            satSeek.progress = saturationPct.coerceIn(0, 200)
            satLabel.text = "Saturation: ${formatRatio(saturationPct)}"
            suppressSeekCallbacks = false
            refreshPresetPills()
            styleBypassBtn()
        }

        for (preset in presets) {
            val btn = Button(activity).apply {
                text = preset.label
                textSize = 11f
                isAllCaps = false
                minHeight = 0
                minimumHeight = 0
                minWidth = 0
                minimumWidth = 0
                setPadding(22, 10, 22, 10)
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT
                ).apply { marginEnd = 8 }
                setOnClickListener {
                    kelvin = preset.kelvin
                    tint = preset.tint
                    exposureStep = preset.exposureStep
                    contrastPct = preset.contrastPct
                    saturationPct = preset.saturationPct
                    activePresetId = preset.id
                    bypassed = false
                    syncSlidersFromState()
                    applyColorGrade(silent = false)
                }
            }
            presetButtons[preset.id] = btn
            presetRow.addView(btn)
        }
        presetScroll.addView(presetRow)
        panel.addView(presetScroll)

        // Scrollable sliders section so panel never clips on landscape phones or tablets
        val slidersScroll = ScrollView(activity)
        val slidersBox = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(0, 2, 0, 4)
        }

        fun makeSliderLabel(initial: String): TextView = TextView(activity).apply {
            text = initial
            setTextColor(pal.textPrimary)
            textSize = 12f
            setPadding(0, 6, 0, 2)
        }

        fun makeSeek(maxVal: Int, initVal: Int, onChange: (Int) -> Unit): SeekBar = SeekBar(activity).apply {
            max = maxVal
            progress = initVal
            progressTintList = ColorStateList.valueOf(pal.accent)
            thumbTintList = ColorStateList.valueOf(pal.accent)
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(sb: SeekBar?, p: Int, fromUser: Boolean) {
                    if (suppressSeekCallbacks) return
                    activePresetId = null
                    bypassed = false
                    onChange(p)
                    refreshPresetPills()
                    styleBypassBtn()
                    applyColorGrade(silent = false)
                }
                override fun onStartTrackingTouch(sb: SeekBar?) {}
                override fun onStopTrackingTouch(sb: SeekBar?) {}
            })
        }

        kelvinLabel = makeSliderLabel("Temperature: ${kelvin}K")
        kelvinSeek = makeSeek(10000, (kelvin - 2000).coerceIn(0, 10000)) { p ->
            kelvin = 2000 + p
            kelvinLabel.text = "Temperature: ${kelvin}K"
        }
        slidersBox.addView(kelvinLabel)
        slidersBox.addView(kelvinSeek)

        tintLabel = makeSliderLabel("Tint (G / M): $tint")
        tintSeek = makeSeek(100, (tint + 50).coerceIn(0, 100)) { p ->
            tint = p - 50
            tintLabel.text = "Tint (G / M): $tint"
        }
        slidersBox.addView(tintLabel)
        slidersBox.addView(tintSeek)

        expLabel = makeSliderLabel("Exposure: ${formatEv(exposureStep)}")
        expSeek = makeSeek(40, (exposureStep + 20).coerceIn(0, 40)) { p ->
            exposureStep = p - 20
            expLabel.text = "Exposure: ${formatEv(exposureStep)}"
        }
        slidersBox.addView(expLabel)
        slidersBox.addView(expSeek)

        conLabel = makeSliderLabel("Contrast: ${formatRatio(contrastPct)}")
        conSeek = makeSeek(125, (contrastPct - 50).coerceIn(0, 125)) { p ->
            contrastPct = 50 + p
            conLabel.text = "Contrast: ${formatRatio(contrastPct)}"
        }
        slidersBox.addView(conLabel)
        slidersBox.addView(conSeek)

        satLabel = makeSliderLabel("Saturation: ${formatRatio(saturationPct)}")
        satSeek = makeSeek(200, saturationPct.coerceIn(0, 200)) { p ->
            saturationPct = p
            satLabel.text = "Saturation: ${formatRatio(saturationPct)}"
        }
        slidersBox.addView(satLabel)
        slidersBox.addView(satSeek)

        slidersScroll.addView(slidersBox)
        val maxSliderH = (activity.resources.displayMetrics.heightPixels * 0.44f).toInt().coerceIn(220, 560)
        panel.addView(slidersScroll, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, maxSliderH))

        // Bottom Action Row: Reset | Bypass | Theme | Hide
        val actionsRow = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(0, 12, 0, 0)
        }

        val resetBtn = Button(activity).apply {
            text = "Reset"
            textSize = 11f
            isAllCaps = false
            minHeight = 0
            minimumHeight = 0
            setPadding(10, 12, 10, 12)
            setTextColor(pal.textPrimary)
            background = GradientDrawable().apply {
                setColor(pal.widgetBg)
                setStroke(2, pal.borderStroke)
                cornerRadius = 12f
            }
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginEnd = 8
            }
            setOnClickListener {
                kelvin = 6500
                tint = 0
                exposureStep = 0
                contrastPct = 100
                saturationPct = 100
                activePresetId = "neutral"
                bypassed = false
                syncSlidersFromState()
                applyColorGrade(silent = false)
            }
        }

        bypassBtn = Button(activity).apply {
            textSize = 11f
            isAllCaps = false
            minHeight = 0
            minimumHeight = 0
            setPadding(10, 12, 10, 12)
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1.15f).apply {
                marginEnd = 8
            }
            setOnClickListener {
                bypassed = !bypassed
                refreshPresetPills()
                styleBypassBtn()
                applyColorGrade(silent = false)
            }
        }
        styleBypassBtn()
        refreshPresetPills()

        val themeBtn = Button(activity).apply {
            text = "Theme"
            textSize = 11f
            isAllCaps = false
            minHeight = 0
            minimumHeight = 0
            setPadding(10, 12, 10, 12)
            setTextColor(pal.textPrimary)
            background = GradientDrawable().apply {
                setColor(pal.cardBg)
                setStroke(2, pal.accent)
                cornerRadius = 12f
            }
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginEnd = 8
            }
            setOnClickListener {
                MpcThemeManager.openThemeDialog(activity) {
                    rootOverlayRef?.let { openPanel(it) }
                    triggerBtn?.let { styleTriggerButton(it) }
                }
            }
        }

        val closeBtn = Button(activity).apply {
            text = "Hide"
            textSize = 11f
            isAllCaps = false
            minHeight = 0
            minimumHeight = 0
            setPadding(10, 12, 10, 12)
            setTextColor(pal.accentInk)
            background = GradientDrawable().apply {
                setColor(pal.accent)
                cornerRadius = 12f
            }
            layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 0.9f)
            setOnClickListener { closePanel() }
        }

        actionsRow.addView(resetBtn)
        actionsRow.addView(bypassBtn)
        actionsRow.addView(themeBtn)
        actionsRow.addView(closeBtn)
        panel.addView(actionsRow)

        val panelW = (activity.resources.displayMetrics.widthPixels * 0.44f).toInt().coerceIn(580, 820)
        val panelLp = FrameLayout.LayoutParams(panelW, FrameLayout.LayoutParams.WRAP_CONTENT).apply {
            gravity = Gravity.TOP or Gravity.END
            topMargin = 28
            marginEnd = 24
        }
        wrapper.addView(panel, panelLp)
        rootOverlay.addView(
            wrapper,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT
            )
        )
        panelContainer = wrapper
    }

    private fun closePanel() {
        panelOpen = false
        suppressUntilHudCycle = true
        panelContainer?.let { p ->
            (p.parent as? ViewGroup)?.removeView(p)
        }
        panelContainer = null
        triggerBtn?.let {
            styleTriggerButton(it)
            it.visibility = View.GONE
        }
    }

    private fun updateStatusBadge() {
        val badge = statusBadge ?: return
        val pal = MpcThemeManager.getPalette(activity)
        val tv = findTextureView(videoContainer)
        if (tv != null) {
            badge.text = if (bypassed) {
                "GPU TextureView: BYPASSED (Showing Original)"
            } else {
                "GPU TextureView: ACTIVE (HW Decode Preserved)"
            }
            badge.setTextColor(if (bypassed) pal.statusBusy else pal.statusReady)
        } else {
            badge.text = "Waiting for GPU TextureView..."
            badge.setTextColor(pal.statusBusy)
        }
    }

    fun applyColorGrade(silent: Boolean = false) {
        val tv = findTextureView(videoContainer)
        if (!silent) {
            updateStatusBadge()
            triggerBtn?.let { styleTriggerButton(it) }
        }
        if (tv == null) return

        if (bypassed || !isGradeModified()) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                tv.setRenderEffect(null)
            }
            tv.setLayerPaint(null)
            tv.invalidate()
            return
        }

        // 1. White Balance (Kelvin + Tint) + Exposure Gain
        val (refR, refG, refB) = kelvinToRgb(6500)
        val (rawR, rawG, rawB) = kelvinToRgb(kelvin)

        val warmCoolBoost = if (kelvin > 6500) 1.35f else 1.0f
        var rGain = 1.0f + ((rawR / refR) - 1.0f) * warmCoolBoost
        var gGain = 1.0f + ((rawG / refG) - 1.0f) * warmCoolBoost
        var bGain = 1.0f + ((rawB / refB) - 1.0f) * warmCoolBoost

        val tintFactor = tint / 100.0f
        gGain *= (1.0f - tintFactor * 0.48f)
        rGain *= (1.0f + tintFactor * 0.14f)
        bGain *= (1.0f + tintFactor * 0.14f)

        val maxChannel = maxOf(rGain, gGain, bGain).coerceAtLeast(1.0f)
        val expGain = 2.0.pow((exposureStep * 0.05).toDouble()).toFloat()
        rGain = ((rGain / maxChannel) * expGain).coerceIn(0.15f, 2.5f)
        gGain = ((gGain / maxChannel) * expGain).coerceIn(0.15f, 2.5f)
        bGain = ((bGain / maxChannel) * expGain).coerceIn(0.15f, 2.5f)

        val cm = ColorMatrix(floatArrayOf(
            rGain, 0f,    0f,    0f, 0f,
            0f,    gGain, 0f,    0f, 0f,
            0f,    0f,    bGain, 0f, 0f,
            0f,    0f,    0f,    1f, 0f
        ))

        // 2. Contrast around mid-gray (128)
        if (contrastPct != 100) {
            val c = contrastPct / 100f
            val t = (1f - c) * 128f
            cm.postConcat(ColorMatrix(floatArrayOf(
                c,  0f, 0f, 0f, t,
                0f, c,  0f, 0f, t,
                0f, 0f, c,  0f, t,
                0f, 0f, 0f, 1f, 0f
            )))
        }

        // 3. Luminance-preserving Saturation
        if (saturationPct != 100) {
            val satMatrix = ColorMatrix().apply { setSaturation(saturationPct / 100f) }
            cm.postConcat(satMatrix)
        }

        val cf = ColorMatrixColorFilter(cm)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            tv.setRenderEffect(RenderEffect.createColorFilterEffect(cf))
        } else {
            val paint = Paint().apply { colorFilter = cf }
            tv.setLayerPaint(paint)
        }
        tv.invalidate()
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

# ==============================================================================
# 7. Force TextureView in VideoPlayerActivity.kt (CRITICAL for live WB!)
#    and wire MpcThemeManager + MpcWhiteBalanceController
# ==============================================================================
total_attach_patched = 0
for kt_file in pathlib.Path("application/vlc-android/src").rglob("*.kt"):
    src = kt_file.read_text(encoding="utf-8")
    new_src, n1 = re.subn(
        r"(attachViews\s*\([^,]+,[^,]+,[^,]+,\s*)false(\s*\))",
        r"\1true\2",
        src,
    )
    new_src, n2 = re.subn(
        r"(attachViews\s*\([^,]+,[^,]+,[^,]+,\s*)USE_TEXTURE_VIEW(\s*\))",
        r"\1true\2",
        new_src,
    )
    if n1 + n2 > 0:
        kt_file.write_text(new_src, encoding="utf-8")
        total_attach_patched += (n1 + n2)
        print(f"Forced TextureView in {kt_file} ({n1 + n2} call(s))")

assert total_attach_patched >= 1, "ERROR: Failed to locate mediaPlayer.attachViews(..., false) to enable TextureView!"

vpa_path = video_dir / "VideoPlayerActivity.kt"
vpa = vpa_path.read_text(encoding="utf-8")

if "mpcWhiteBalance" not in vpa:
    vpa = re.sub(
        r"(var videoLayout:\s*VLCVideoLayout\?\s*=\s*null)",
        r"\1\n    private var mpcWhiteBalance: MpcWhiteBalanceController? = null",
        vpa,
        count=1,
    )
    anchor = "videoLayout = findViewById(R.id.video_layout)"
    assert anchor in vpa, "ERROR: videoLayout anchor not found in VideoPlayerActivity.kt"
    vpa = vpa.replace(
        anchor,
        anchor + "\n        val overlayRoot = findViewById<android.view.ViewGroup>(android.R.id.content)\n"
                 "        videoLayout?.let { vl ->\n"
                 "            mpcWhiteBalance = MpcWhiteBalanceController(this, vl).also { it.attachOverlayButton(overlayRoot) }\n"
                 "        }",
        1,
    )
    vpa_path.write_text(vpa, encoding="utf-8")
    print("Hooked MpcWhiteBalanceController into VideoPlayerActivity.kt")

# Install MpcThemeManager across all library & settings activities via BaseActivity.kt
base_hooked = False
for base_kt in pathlib.Path("application/vlc-android/src").rglob("BaseActivity.kt"):
    btxt = base_kt.read_text(encoding="utf-8")
    if "MpcThemeManager.install" not in btxt and "super.onCreate(savedInstanceState)" in btxt:
        btxt = btxt.replace(
            "super.onCreate(savedInstanceState)",
            "super.onCreate(savedInstanceState)\n        org.videolan.vlc.gui.video.MpcThemeManager.install(application)",
            1,
        )
        base_kt.write_text(btxt, encoding="utf-8")
        base_hooked = True
        print(f"Hooked MpcThemeManager into {base_kt}")

assert base_hooked, "ERROR: BaseActivity.kt hook not applied!"
print("MPC_UMBRELLA_V2_1_PATCH_COMPLETE")
PY
