package dev.magictiles.android

import android.content.Intent
import android.net.Uri
import android.content.Context
import android.content.res.Configuration
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import dev.magictiles.android.settings.AccountPage
import dev.magictiles.android.settings.tr
import dev.magictiles.android.game.GameScreen
import dev.magictiles.android.library.LibraryScreen
import dev.magictiles.android.model.*
import dev.magictiles.android.player.*
import dev.magictiles.android.settings.SettingsScreen
import dev.magictiles.android.sources.SourcesScreen
import dev.magictiles.android.sources.SourceMaintenance
import java.util.Locale

class MainActivity : ComponentActivity() {
    private var shared by mutableStateOf(listOf<Uri>())
    private var sharedType by mutableStateOf("")
    private var notificationPlayerRequest by mutableStateOf(false)
    @Suppress("DEPRECATION")
    private fun receive(incoming: Intent?) {
        val src = incoming ?: return
        if(src.action==OPEN_PLAYBACK_ACTION){
            notificationPlayerRequest=true
            return
        }
        val type = src.type.orEmpty()
        if (!type.startsWith("audio/") && type != "application/vnd.magictiles.vion") return
        val values = when(src.action) {
            Intent.ACTION_VIEW -> listOfNotNull(src.data)
            Intent.ACTION_SEND -> listOfNotNull(src.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
            Intent.ACTION_SEND_MULTIPLE -> src.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty().take(128)
            else -> emptyList()
        }
        shared = values.distinct().filter { it.scheme == "content" && it.authority != null &&
            it.authority != packageName && !it.authority.orEmpty().startsWith("$packageName.") }
        sharedType = type
    }
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        // The media card is a one-shot navigation event, not a new task identity.
        if(intent.action!=OPEN_PLAYBACK_ACTION)setIntent(intent)
        receive(intent)
    }

    override fun onSaveInstanceState(outState:Bundle){
        outState.putBoolean("music.pendingPlayerRequest",notificationPlayerRequest)
        super.onSaveInstanceState(outState)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // All app appearances draw dark content behind the system bars,
        // even when the device is configured to use its light theme.
        val lightIcons = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
        enableEdgeToEdge(statusBarStyle = lightIcons, navigationBarStyle = lightIcons)
        if(savedInstanceState==null || intent?.action!=OPEN_PLAYBACK_ACTION)receive(intent)
        if(savedInstanceState?.getBoolean("music.pendingPlayerRequest")==true)notificationPlayerRequest=true
        setContent {
            MagicTiles(notificationPlayerRequest) { notificationPlayerRequest=false }
            if(shared.isNotEmpty()) IncomingDocuments(shared,sharedType) {
                shared = emptyList(); setIntent(Intent(this, MainActivity::class.java))
            }
        }
    }
}

private val spectrum = darkColorScheme(primary = Color(0xffc7eaad), onPrimary = Color(0xff111310),
    background = Color(0xff111310), surface = Color(0xff232621), onSurface = Color.White,
    onBackground = Color.White, surfaceContainer = Color(0xff232621), secondary = Color(0xffb7c8ac))
private val apple = darkColorScheme(primary = Color(0xffff375f), onPrimary = Color.White,
    background = Color(0xff09090b), surface = Color(0xff242426), onSurface = Color.White,
    onBackground = Color.White, surfaceContainer = Color(0xff262629), secondary = Color(0xffbababe))

@Composable internal fun MagicTiles(openPlayer:Boolean=false, onPlayerOpened:()->Unit={}) {
    val context = LocalContext.current
    SourceMaintenance()
    val currentConfig = LocalConfiguration.current
    val prefs = remember { context.getSharedPreferences("interface", Context.MODE_PRIVATE) }
    var language by rememberSaveable { mutableStateOf(prefs.getString("language", "system") ?: "system") }
    val config = remember(currentConfig, language) { Configuration(currentConfig).apply {
        if (language != "system") setLocale(Locale.forLanguageTag(language))
    } }
    // A real Activity context is required by document pickers and media controls. Override
    // resources for Compose, never replace LocalContext with a non-Activity wrapper.
    var intro by rememberSaveable { mutableStateOf(!prefs.getBoolean("intro.v1", false)) }
    var mode by rememberSaveable { mutableStateOf(if (context.getSharedPreferences("magic.settings",Context.MODE_PRIVATE).getBoolean("startupMusic",false)) "music" else "game") }
    var tab by rememberSaveable { mutableIntStateOf(1) }
    var overlay by rememberSaveable { mutableStateOf("") }
    var recapOpen by remember { mutableStateOf(false) }
    var appearanceName by rememberSaveable { mutableStateOf(prefs.getString("appearance","Spectrum") ?: "Spectrum") }
    val look = Appearance.entries.firstOrNull { it.name == appearanceName } ?: Appearance.Spectrum
    val selectAppearance: (Appearance) -> Unit = {
        appearanceName = it.name; prefs.edit().putString("appearance", it.name).apply()
    }
    val selectLanguage: (String) -> Unit = { value ->
        language = value.takeIf { it == "en" || it == "ru" } ?: "system"
        prefs.edit().putString("language", language).apply()
    }
    LaunchedEffect(openPlayer,intro){
        if(openPlayer && !intro){
            overlay = ""; recapOpen = false
            mode = "music"; tab = 1
            onPlayerOpened()
        }
    }
    val scenes = rememberSaveableStateHolder()
    CompositionLocalProvider(LocalConfiguration provides config, LocalAppearance provides look) {
      MaterialTheme(colorScheme = if (intro || mode == "game" || look == Appearance.Spectrum) spectrum else apple) {
        Surface(modifier = Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
          Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Vertical)).imePadding()) {
            if (intro) {
                scenes.SaveableStateProvider("intro") {
                    Introduction(language, selectLanguage,
                        openAccount = { overlay = "account" }, finish = { tips ->
                            prefs.edit().putBoolean("intro.v1", true).putBoolean("tips", tips).apply()
                            intro = false
                        })
                }
            } else {
                val playback = rememberPlayback()
                val onPlay: (List<Track>, Int) -> Unit = { tracks, index ->
                    if (index in tracks.indices) playback.play(tracks, index)
                }
                BackHandler(enabled = overlay.isEmpty() && mode == "music") {
                    if (tab != 1) tab = 1 else { playback.stop(); mode = "game" }
                }
                AnimatedContent(mode, transitionSpec = {
                    val down = targetState == "music"
                    (slideInVertically(tween(370)) { if (down) it else -it / 4 } + fadeIn(tween(220)))
                        .togetherWith(slideOutVertically(tween(370)) { if (down) -it / 4 else it } + fadeOut(tween(220)))
                }, label = "game and music modes") { visibleMode ->
                    if (visibleMode == "game") scenes.SaveableStateProvider("game") {
                        GameScreen(onMusic = { tab = 1; mode = "music" })
                    } else if (tab == 2) Box(Modifier.fillMaxSize()) {
                        // Hiding the dock must not resize Settings in the middle of the recap morph.
                        // Reserve the measured dock only at the end of Settings' scrollable contents.
                        val density = LocalDensity.current
                        var dockHeight by remember { mutableStateOf(114.dp) }
                        scenes.SaveableStateProvider("tab:2") {
                            SettingsScreen(onAppearance = selectAppearance, onSources = { overlay = "sources" },
                                onRecapVisibility = { recapOpen = it }, onGuide = { overlay = "guide" },
                                onLanguage = selectLanguage, contentBottomPadding = dockHeight)
                        }
                        if (!recapOpen) Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth().onSizeChanged {
                            dockHeight = with(density) { it.height.toDp() }
                        }) {
                            MiniPlayer(playback, onExpand = { overlay = "player" })
                            ModeDock(tab, { tab = it }, { playback.stop(); mode = "game" }, look)
                        }
                    } else Column(Modifier.fillMaxSize()) {
                        Box(Modifier.weight(1f)) {
                            scenes.SaveableStateProvider("tab:$tab") {
                                when (tab) {
                                    0 -> LibraryScreen(onPlay = onPlay, onSources = { overlay = "sources" },
                                        onEnqueue = playback::enqueue, currentTrackId = playback.track?.id)
                                    1 -> PlayerScreen(playback, onSources = { overlay = "sources" }, onClose = { tab = 0 })
                                }
                            }
                        }
                        if (tab != 1) MiniPlayer(playback, onExpand = { overlay = "player" })
                        ModeDock(tab, { tab = it }, { playback.stop(); mode = "game" }, look)
                    }
                }
                if (overlay == "player" || overlay == "sources") {
                    BackHandler { overlay = "" }
                    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                        if (overlay == "player") PlayerScreen(playback, onSources = { overlay = "sources" }, onClose = { overlay = "" })
                        else SourcesScreen(onBack = { overlay = "" }, onPlay = onPlay)
                    }
                }
            }
            if (overlay == "guide") {
                BackHandler { overlay = "" }
                Surface(Modifier.fillMaxSize()) { LearningCenter(onBack = { overlay = "" }, onReplay = {
                    scenes.removeState("intro"); overlay = ""; intro = true
                }) }
            }
            if (overlay == "account") {
                BackHandler { overlay = "" }
                Surface(Modifier.fillMaxSize()) { AccountPage { overlay = "" } }
            }
          }
        }
      }
    }
}

private class Slant(private val left: Boolean, private val right: Boolean) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline {
        val n = minOf(size.width / 4, size.height * .18f)
        return Outline.Generic(Path().apply {
            moveTo(if (left) n else 0f,0f); lineTo(size.width,0f)
            lineTo(if (right) size.width - n else size.width,size.height)
            lineTo(0f,size.height); close()
        })
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable private fun ModeDock(tab: Int, select: (Int) -> Unit, returnToGame: () -> Unit, look: Appearance) {
    val isSpectrum = look == Appearance.Spectrum
    val pill = look == Appearance.IOS26
    val shape = if (pill) RoundedCornerShape(32.dp) else RectangleShape
    val names = listOf(tr("Music library"),tr("Player"),tr("Settings"))
    val icons = listOf(Icons.Default.LibraryMusic,Icons.Default.PlayArrow,Icons.Default.Settings)
    val ids = listOf("Open library","Open player","Open settings")
    val returnLabel = tr("Return to game")
    val marker = if (isSpectrum) MaterialTheme.colorScheme.primary else Color(0xff47474c)
    BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = if (pill) 12.dp else 6.dp, vertical = 4.dp)
        .height(60.dp).clip(shape).background(MaterialTheme.colorScheme.surface).selectableGroup()) {
        val itemWidth = maxWidth / 3
        val x by animateDpAsState(itemWidth * tab, tween(230), label = "dock selection")
        Box(Modifier.offset(x = x + 3.dp).align(Alignment.CenterStart).width(itemWidth - 6.dp).height(50.dp)
            .background(marker, if (isSpectrum) Slant(tab != 0,tab != 2) else RoundedCornerShape(if (pill) 28.dp else 9.dp)))
        Row(Modifier.fillMaxSize()) { names.forEachIndexed { index, title ->
            val selected = index == tab
            val ink = if (!selected) Color.LightGray else if (isSpectrum) Color(0xff111310) else MaterialTheme.colorScheme.primary
            Column(Modifier.weight(1f).fillMaxHeight().combinedClickable(
                onLongClick = if (index == 1) returnToGame else null,
                onLongClickLabel = if (index == 1) returnLabel else null, role = Role.Tab,
                onClick = { select(index) }
            ).semantics { contentDescription = ids[index]; this.selected = selected },
                verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
                Icon(icons[index], contentDescription = null, modifier = Modifier.size(21.dp), tint = ink)
                Text(title, color = ink, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        } }
    }
}
