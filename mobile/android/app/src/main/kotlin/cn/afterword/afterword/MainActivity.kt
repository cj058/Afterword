package cn.afterword.afterword

import android.app.Application
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.compose.*
import coil.compose.AsyncImage
import java.io.File
import java.time.*
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent { Journal(intent.getStringExtra("screen") ?: "今日") }
    }
}

data class Page(
    val day: LocalDate = LocalDate.now(),
    val tasks: List<Row> = emptyList(),
    val entries: List<Row> = emptyList(),
    val settings: Row = emptyMap(),
    val words: List<Row> = emptyList(),
    val pages: Row = emptyMap(),
)

class JournalModel(app: Application) : AndroidViewModel(app) {
    val store = Store(app)
    val page = MutableStateFlow(Page())
    var message by mutableStateOf("")
    var busy by mutableStateOf(false)
    var syncStatus by mutableStateOf("本机离线可用")
    private var selected = LocalDate.now()
    @OptIn(ExperimentalCoroutinesApi::class) private val io = Dispatchers.IO.limitedParallelism(1)

    init {
        load()
    }

    fun load(day: LocalDate? = null, update: Store.() -> Unit = {}) {
        if (day != null) selected = day
        val requested = selected
        viewModelScope.launch {
            try {
                val fresh =
                    withContext(io) {
                        store.atomic {
                            update.invoke(this)
                            val plans = plans(requested)
                            val books =
                                plans
                                    .mapNotNull { it["book"] }
                                    .filter { it.isNotBlank() }
                                    .distinct()
                            Page(
                                requested,
                                plans,
                                activities(requested),
                                rows(
                                        "SELECT * FROM settings WHERE key IN ('theme','wallpaper','wallpaperVisibility','reminders','daily-listening')"
                                    )
                                    .associate { it.getValue("key") to it.getValue("value") },
                                rows("SELECT * FROM words ORDER BY due"),
                                books.mapNotNull { b -> lastPage(b)?.let { b to it } }.toMap(),
                            )
                        }
                    }
                if (selected == requested) page.value = fresh
                withContext(io) { Reminder.schedule(getApplication(), store) }
            } catch (e: Exception) {
                message = "操作未完成，请检查本机存储或提醒权限"
            }
        }
    }

    fun sync(
        code: String = "",
        account: String = "",
        password: String = "",
        invite: String? = null,
    ) {
        if (busy || BuildConfig.API.isBlank()) return
        busy = true
        viewModelScope.launch {
            syncStatus = "正在同步…"
            syncStatus =
                try {
                    withContext(Dispatchers.IO) {
                        Cloud(store, getApplication()).sync(code, account, password, invite)
                    }
                } catch (_: Exception) {
                    "暂未同步，已保留本机数据。请检查网络或重新绑定。"
                }
            busy = false
            load()
        }
    }
}

@Composable
fun Journal(start: String, model: JournalModel = viewModel()) {
    val page by model.page.collectAsState()
    val nav = rememberNavController()
    val current = nav.currentBackStackEntryAsState().value?.destination?.route ?: start
    val tabs = listOf("今日", "计划", "记录")
    var form by remember { mutableStateOf<Form?>(null) }
    var lessonTask by rememberSaveable { mutableStateOf<String?>(null) }
    val night = page.settings["theme"] == "night"
    val paper = if (page.settings["theme"] == "forest") Color(0xFFE8EDE5) else Color(0xFFFCFAF5)
    val accent = Color(0xFF176451)
    val colors =
        if (night)
            darkColorScheme(
                primary = Color(0xFFB7CEBB),
                background = Color(0xFF1D2521),
                surface = Color(0xFF1D2521),
            )
        else
            lightColorScheme(
                primary = accent,
                background = paper,
                surface = paper,
                onSurface = Color(0xFF20231F),
                onBackground = Color(0xFF20231F),
                onSurfaceVariant = Color(0xFF58645F),
                outlineVariant = Color(0xFFDEDCD5),
            )
    val snack = remember { SnackbarHostState() }
    LaunchedEffect(model.message) {
        if (model.message.isNotEmpty()) {
            snack.showSnackbar(model.message)
            model.message = ""
        }
    }
    LaunchedEffect(current) {
        if (current == "今日") model.load(LocalDate.now())
        var date = LocalDate.now()
        while (true) {
            delay(30000)
            if (date != LocalDate.now()) {
                date = LocalDate.now()
                model.load(if (current == "今日") date else null)
            }
        }
    }
    LaunchedEffect(Unit) {
        while (true) {
            if (!BuildConfig.ACCOUNTS) model.sync()
            delay(120000)
        }
    }
    fun open(f: Form) {
        val task = f.row
        when {
            f.mode == "听读" || f.mode == "记录" && task["kind"] == "english" -> {
                lessonTask = task["id"]
                nav.navigate("听读")
            }
            f.mode == "记录" && task["kind"] == "general" ->
                model.load { change("activity", "complete:" + task["id"], activity(task, 0)) }
            else -> form = f
        }
    }
    MaterialTheme(colorScheme = colors) {
        Scaffold(
            snackbarHost = { SnackbarHost(snack) },
            bottomBar = {
                if (current in tabs)
                    NavigationBar(containerColor = colors.surface, tonalElevation = 0.dp) {
                        tabs.forEachIndexed { i, name ->
                            NavigationBarItem(
                                current == name,
                                {
                                    if (current != name)
                                        nav.navigate(name) {
                                            popUpTo("今日")
                                            launchSingleTop = true
                                        }
                                },
                                icon = {
                                    Icon(
                                        listOf(
                                            Icons.Outlined.Home,
                                            Icons.Outlined.DateRange,
                                            Icons.AutoMirrored.Outlined.List,
                                        )[i],
                                        null,
                                    )
                                },
                                label = {
                                    Text(
                                        name,
                                        fontWeight =
                                            if (current == name) FontWeight.Bold
                                            else FontWeight.Normal,
                                    )
                                },
                                colors =
                                    NavigationBarItemDefaults.colors(
                                        selectedIconColor = colors.primary,
                                        selectedTextColor = colors.primary,
                                        indicatorColor = colors.primary.copy(alpha = .12f),
                                    ),
                            )
                        }
                    }
            },
        ) { padding ->
            Box(Modifier.fillMaxSize().padding(padding), contentAlignment = Alignment.TopCenter) {
                page.settings["wallpaper"]
                    ?.takeIf { it.isNotBlank() }
                    ?.let {
                        AsyncImage(
                            File(it),
                            null,
                            Modifier.matchParentSize(),
                            contentScale = ContentScale.Crop,
                            alpha =
                                page.settings["wallpaperVisibility"]
                                    ?.toFloatOrNull()
                                    ?.coerceIn(0f, 1f) ?: .25f,
                        )
                    }
                NavHost(
                    nav,
                    startDestination = "今日",
                    modifier = Modifier.widthIn(max = 680.dp).fillMaxSize(),
                ) {
                    composable("今日") { Agenda(page, model, "今日", ::open) { nav.navigate("偏好") } }
                    composable("计划") { Agenda(page, model, "计划", ::open) {} }
                    composable("记录") { Agenda(page, model, "记录", ::open) {} }
                    composable("偏好") { Settings(page, model) { nav.popBackStack() } }
                    composable("听读") { Lesson(model, page, lessonTask) { nav.popBackStack() } }
                }
                LaunchedEffect(Unit) { if (start == "听读") nav.navigate("听读") }
            }
        }
        form?.let { Editor(it, page, model) { form = null } }
    }
}

@Composable
fun Heading(title: String) =
    Text(
        title,
        fontSize = 23.sp,
        lineHeight = 32.sp,
        fontWeight = FontWeight.SemiBold,
        modifier = Modifier.padding(vertical = 12.dp),
    )

@Composable
fun Primary(text: String, enabled: Boolean = true, action: () -> Unit) {
    Button(
        action,
        Modifier.fillMaxWidth().heightIn(min = 52.dp),
        enabled = enabled,
        shape = RoundedCornerShape(10.dp),
    ) {
        Text(text, fontSize = 16.sp)
    }
}

@Composable
fun Agenda(
    page: Page,
    model: JournalModel,
    tab: String,
    open: (Form) -> Unit,
    settings: () -> Unit,
) {
    val today = LocalDate.now()
    val week = page.day.monday()
    var expanded by rememberSaveable { mutableStateOf(false) }
    val daily = tab == "今日"
    val tasks = page.tasks.filter { !daily || it["date"] == today.toString() }
    val pending = tasks.filter { it["status"] == "pending" }
    val done = tasks - pending.toSet()
    val primary = MaterialTheme.colorScheme.primary
    Column(
        Modifier.fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 24.dp, vertical = 16.dp)
    ) {
        if (daily) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    "${today.monthValue}月${today.dayOfMonth}日   星期${"一二三四五六日"[today.dayOfWeek.value-1]}",
                    Modifier.weight(1f),
                    color = primary,
                    fontWeight = FontWeight.SemiBold,
                )
                IconButton(settings) { Icon(Icons.Outlined.Settings, "偏好与外观") }
            }
            Heading("今日安排")
        } else {
            Heading(if (tab == "计划") "每周计划" else "本周记录")
            Row(
                Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                IconButton({ model.load(week.minusWeeks(1)) }) {
                    Icon(Icons.AutoMirrored.Outlined.KeyboardArrowLeft, "上一周")
                }
                TextButton({ model.load(today) }) { Text("$week · 回本周") }
                IconButton({ model.load(week.plusWeeks(1)) }) {
                    Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, "下一周")
                }
            }
        }
        HorizontalDivider()
        if (tab == "记录") {
            val minutes = page.entries.sumOf { it.getValue("minutes").toInt() }
            Heading("$minutes 分钟 · ${page.entries.size} 次")
            for ((kind, label) in kinds) {
                val items = page.entries.filter { it["kind"] == kind }
                if (items.isNotEmpty())
                    Text(
                        "$label   ${items.sumOf { it.getValue("minutes").toInt() }} 分钟",
                        color = primary,
                    )
            }
            TextButton({ open(Form("补记")) }) { Text("＋ 补记活动") }
            if (page.entries.isEmpty()) Text("本周还没有记录")
            page.entries.forEach { r ->
                Column(
                    Modifier.fillMaxWidth()
                        .clickable { open(Form("更正", r)) }
                        .padding(vertical = 16.dp)
                ) {
                    Text(r.getValue("title"), fontSize = 18.sp, fontWeight = FontWeight.Medium)
                    Text(
                        listOfNotNull(
                                r["occurred_at"]?.take(10),
                                r["minutes"] + " 分钟",
                                r["end_page"]?.let { "读到第 $it 页" },
                                r["distance"]?.let { "$it 公里" },
                            )
                            .joinToString(" · ")
                    )
                    if (!r["note"].isNullOrBlank()) Text(r.getValue("note"))
                }
                HorizontalDivider()
            }
        } else {
            if (daily && pending.isNotEmpty()) {
                val task = pending.first()
                val kind = task["kind"]
                Spacer(Modifier.height(12.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        "先做这件 · " + kinds[kind],
                        Modifier.weight(1f),
                        color = primary,
                        fontWeight = FontWeight.SemiBold,
                    )
                    Options(task, model, open)
                }
                Text(
                    task.getValue("title"),
                    fontSize = 30.sp,
                    lineHeight = 40.sp,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    listOfNotNull(task["time"], task["target"] + " 分钟").joinToString("   ·   "),
                    Modifier.padding(vertical = 10.dp),
                )
                page.pages[task["book"]]?.let { Text("上次读到第 $it 页") }
                Spacer(Modifier.height(12.dp))
                Primary(
                    when (kind) {
                        "reading" -> "继续阅读"
                        "english" -> "开始听读"
                        "exercise" -> "记录运动"
                        else -> "完成这件事"
                    }
                ) {
                    open(Form("记录", task))
                }
                Spacer(Modifier.height(24.dp))
                HorizontalDivider()
                if (pending.size > 1)
                    Text("接下来 · ${pending.size-1}", Modifier.padding(vertical = 14.dp))
            }
            if (pending.isEmpty()) {
                Heading(if (tasks.isEmpty()) (if (daily) "今天还没有安排" else "本周还没有安排") else "安排已结束")
                Primary("安排一件事") { open(Form("新增", date = if (daily) today else null)) }
            }
            val remaining = if (daily) pending.drop(1) else pending
            remaining
                .groupBy { it["date"] }
                .toSortedMap(compareBy<String?> { it ?: "" })
                .forEach { (date, list) ->
                    if (!daily)
                        Text(date ?: "本周待安排", Modifier.padding(vertical = 12.dp), color = primary)
                    list.forEach { TaskLine(it, model, open) }
                }
            if (pending.isNotEmpty())
                TextButton({ open(Form("新增", date = if (daily) today else null)) }) {
                    Text("＋ 再安排一件事")
                }
            if (done.isNotEmpty()) {
                TextButton({ expanded = !expanded }) {
                    Text("已完成与跳过 · ${done.size}   " + if (expanded) "收起" else "展开")
                }
                if (expanded) done.forEach { TaskLine(it, model, open) }
            }
            if (daily) {
                HorizontalDivider(Modifier.padding(vertical = 16.dp))
                Row(
                    Modifier.fillMaxWidth().clickable { open(Form("听读")) }.padding(vertical = 14.dp)
                ) {
                    Icon(Icons.Outlined.PlayArrow, null)
                    Text("英语听读", Modifier.weight(1f).padding(horizontal = 16.dp))
                    Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null)
                }
            }
        }
    }
}

@Composable
fun TaskLine(task: Row, model: JournalModel, open: (Form) -> Unit) {
    val pending = task["status"] == "pending"
    val status =
        when (task["status"]) {
            "completed" -> "已完成"
            "skipped" -> "已跳过"
            else -> task["target"] + " 分钟"
        }
    Row(
        Modifier.fillMaxWidth()
            .clickable(enabled = pending) { open(Form("记录", task)) }
            .padding(vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(
                task.getValue("title"),
                fontSize = 17.sp,
                color = LocalContentColor.current.copy(alpha = if (pending) 1f else .58f),
            )
            Text(
                "${task["time"] ?: kinds[task["kind"]]} · $status",
                fontSize = 14.sp,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        Options(task, model, open)
    }
    HorizontalDivider()
}

@Composable
fun Options(task: Row, model: JournalModel, open: (Form) -> Unit) {
    var show by remember { mutableStateOf(false) }
    val id = task.getValue("id")
    Box {
        IconButton({ show = true }) { Icon(Icons.Outlined.MoreVert, "任务选项") }
        DropdownMenu(show, { show = false }) {
            val actions =
                if (task["status"] == "pending") listOf("设为首项", "编辑", "改期", "跳过")
                else listOf("重新继续")
            actions.forEach { action ->
                DropdownMenuItem(
                    { Text(action) },
                    {
                        show = false
                        when (action) {
                            "编辑",
                            "改期" -> open(Form(action, task))
                            "设为首项" ->
                                model.load {
                                    sql("UPDATE occurrences SET focus=0")
                                    sql("UPDATE occurrences SET focus=1 WHERE id=?", id)
                                }
                            else ->
                                model.load {
                                    change(
                                        "status",
                                        id,
                                        json(
                                            "status" to if (action == "跳过") "skipped" else "pending"
                                        ),
                                    )
                                }
                        }
                    },
                )
            }
        }
    }
}
