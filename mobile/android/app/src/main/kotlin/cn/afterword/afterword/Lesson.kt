package cn.afterword.afterword

import android.content.ComponentName
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.media3.common.*
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.*
import java.time.*
import kotlinx.coroutines.*
import org.json.JSONObject

private const val article = "after-the-show"
private val glossary = mapOf("seat" to "座位", "song" to "歌曲", "expect" to "预料；期待")

class Playback : MediaSessionService() {
    private lateinit var session: MediaSession
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    override fun onCreate() {
        super.onCreate()
        val player = ExoPlayer.Builder(this).build()
        player.setAudioAttributes(AudioAttributes.DEFAULT, true)
        player.setHandleAudioBecomingNoisy(true)
        session = MediaSession.Builder(this, player).build()
        scope.launch {
            val store = Store(applicationContext)
            try {
                val position =
                    withContext(Dispatchers.IO) {
                        store
                            .rows("SELECT position_ms FROM progress WHERE article_id=?", article)
                            .firstOrNull()
                            ?.get("position_ms")
                            ?.toLong() ?: 0L
                    }
                player.setMediaItem(
                    MediaItem.Builder()
                        .setUri("asset:///lesson/$article.wav")
                        .setMediaMetadata(
                            MediaMetadata.Builder()
                                .setTitle("After the Show")
                                .setArtist("Afterword")
                                .build()
                        )
                        .build(),
                    position,
                )
                player.prepare()
                var last = position
                // 进度由服务保存，离开听读页面后仍持续记录。
                while (isActive) {
                    delay(1000)
                    val ms = player.currentPosition
                    if (ms != last) {
                        withContext(Dispatchers.IO) {
                            store.change("progress", article, json("positionMs" to ms))
                        }
                        last = ms
                    }
                }
            } finally {
                store.close()
            }
        }
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo) = session

    override fun onDestroy() {
        scope.cancel()
        session.player.release()
        session.release()
        super.onDestroy()
    }
}

@Composable
fun Lesson(model: JournalModel, page: Page, taskId: String?, back: () -> Unit) {
    val context = LocalContext.current
    val data = remember {
        JSONObject(context.assets.open("lesson/lesson.json").bufferedReader().use { it.readText() })
    }
    val lines = data.getJSONArray("sentences")
    var player by remember { mutableStateOf<MediaController?>(null) }
    var position by remember { mutableLongStateOf(0) }
    var playing by remember { mutableStateOf(false) }
    var translation by rememberSaveable { mutableStateOf(true) }
    var loop by remember { mutableIntStateOf(-1) }
    var search by remember { mutableStateOf("") }
    var words by remember { mutableStateOf(false) }
    val pronunciation = remember { ExoPlayer.Builder(context).build() }
    DisposableEffect(pronunciation) { onDispose { pronunciation.release() } }
    fun pronounce(word: String) {
        if (word !in glossary) return
        loop = -1
        player?.pause()
        pronunciation.setMediaItem(MediaItem.fromUri("asset:///lesson/$word.wav"))
        pronunciation.prepare()
        pronunciation.play()
    }
    var rate by remember { mutableFloatStateOf(1f) }
    DisposableEffect(Unit) {
        val token = SessionToken(context, ComponentName(context, Playback::class.java))
        val future = MediaController.Builder(context, token).buildAsync()
        future.addListener(
            { player = runCatching { future.get() }.getOrNull() },
            ContextCompat.getMainExecutor(context),
        )
        onDispose { MediaController.releaseFuture(future) }
    }
    LaunchedEffect(player, loop) {
        val p = player ?: return@LaunchedEffect
        while (true) {
            position = p.currentPosition
            playing = p.isPlaying
            if (loop >= 0 && position >= lines.getJSONObject(loop).getLong("end")) {
                p.seekTo(lines.getJSONObject(loop).getLong("start"))
                p.play()
            }
            delay(100)
        }
    }
    Column(Modifier.fillMaxSize().padding(horizontal = 20.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            TextButton(back) { Text("返回") }
            Text("英语听读", Modifier.weight(1f))
            TextButton({ words = !words }) { Text(if (words) "课文" else "生词本") }
        }
        if (words) {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                Heading("生词本 · ${page.words.size}")
                if (page.words.isEmpty()) Text("在课文中点击单词即可收藏。")
                page.words.forEach { r ->
                    val word = r.getValue("word")
                    Heading(word + "  " + r.getValue("meaning"))
                    if (word in glossary) TextButton({ pronounce(word) }) { Text("播放发音") }
                    for (i in 0 until lines.length()) {
                        val line = lines.getJSONObject(i)
                        if (line.getString("id") == r["sentence_id"]) Text(line.getString("en"))
                    }
                    if (r.getValue("due").localStamp() <= LocalDateTime.now()) {
                        Row(Modifier.horizontalScroll(rememberScrollState())) {
                            listOf("重来", "困难", "记得", "熟悉").forEachIndexed { rating, label ->
                                TextButton({
                                    model.load {
                                        change(
                                            "review",
                                            uuid(),
                                            json(
                                                "word" to word,
                                                "rating" to rating,
                                                "reviewedAt" to Instant.now().toString(),
                                                "scheduler" to "afterword-interval-v1",
                                            ),
                                        )
                                    }
                                }) {
                                    Text(label)
                                }
                            }
                        }
                    } else Text("下次复习 " + r.getValue("due").take(16).replace('T', ' '))
                }
            }
            return@Column
        }
        Heading(data.getString("title"))
        Slider(
            position.toFloat().coerceIn(0f, data.getInt("durationMs").toFloat()),
            {
                loop = -1
                player?.seekTo(it.toLong())
            },
            valueRange = 0f..data.getInt("durationMs").toFloat(),
        )
        Row(Modifier.horizontalScroll(rememberScrollState())) {
            Button(
                {
                    player?.let {
                        if (playing) it.pause()
                        else {
                            if (it.playbackState == Player.STATE_ENDED) it.seekTo(0)
                            it.play()
                        }
                    }
                },
                enabled = player != null,
            ) {
                Text(if (playing) "暂停" else "播放")
            }
            TextButton({
                rate =
                    when (rate) {
                        1f -> 1.25f
                        1.25f -> .75f
                        else -> 1f
                    }
                player?.setPlaybackSpeed(rate)
            }) {
                Text("$rate ×")
            }
            TextButton({ translation = !translation }) { Text(if (translation) "隐藏译文" else "显示译文") }
        }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState())) {
            OutlinedTextField(search, { search = it }, label = { Text("搜索本课") })
            for (i in 0 until lines.length()) {
                val s = lines.getJSONObject(i)
                val en = s.getString("en")
                val zh = s.getString("zh")
                if (!(en + zh).contains(search, true)) continue
                val start = s.getLong("start")
                val active = position in start until s.getLong("end")
                Column(
                    Modifier.fillMaxWidth()
                        .clickable {
                            loop = -1
                            player?.seekTo(start)
                            player?.play()
                        }
                        .padding(vertical = 12.dp)
                ) {
                    Text(
                        en,
                        fontSize = 19.sp,
                        lineHeight = 28.sp,
                        color =
                            if (active) MaterialTheme.colorScheme.primary
                            else LocalContentColor.current,
                        fontWeight = if (active) FontWeight.Bold else FontWeight.Normal,
                    )
                    if (translation) Text(zh)
                    Row(Modifier.horizontalScroll(rememberScrollState())) {
                        TextButton({
                            loop = if (loop == i) -1 else i
                            player?.seekTo(start)
                            player?.play()
                        }) {
                            Text(if (loop == i) "取消循环" else "单句循环")
                        }
                        glossary
                            .filterKeys { en.contains(it, true) }
                            .forEach { (word, meaning) ->
                                TextButton({ pronounce(word) }) { Text("发音") }
                                TextButton(
                                    {
                                        model.load {
                                            change(
                                                "word",
                                                word,
                                                json(
                                                    "meaning" to meaning,
                                                    "sentenceId" to s.getString("id"),
                                                ),
                                            )
                                        }
                                    },
                                    enabled = page.words.none { it["word"] == word },
                                ) {
                                    Text("＋ $word · $meaning")
                                }
                            }
                    }
                }
                HorizontalDivider()
            }
        }
        Primary("完成听读") {
            val task =
                page.tasks.find { it["id"] == taskId }
                    ?: mapOf("title" to "After the Show", "kind" to "english")
            player?.pause()
            model.load { change("activity", uuid(), activity(task, 1)) }
            back()
        }
    }
}
