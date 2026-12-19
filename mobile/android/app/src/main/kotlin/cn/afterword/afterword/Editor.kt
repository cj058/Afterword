package cn.afterword.afterword

import android.app.DatePickerDialog
import android.app.TimePickerDialog
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import java.time.*
import kotlinx.coroutines.*
import org.json.JSONArray

data class Form(val mode: String, val row: Row = emptyMap(), val date: LocalDate? = null)

fun activity(row: Row, minutes: Int) =
    json(
        "occurrenceId" to row["id"],
        "kind" to row["kind"],
        "title" to row["title"],
        "occurredAt" to Instant.now().toString(),
        "minutes" to minutes,
        "finish" to true,
        "startPage" to null,
        "endPage" to null,
        "distance" to null,
        "note" to "",
    )

@Composable
fun Editor(form: Form, page: Page, model: JournalModel, close: () -> Unit) {
    val context = LocalContext.current
    val r = form.row
    val mode = form.mode
    val new = mode == "新增"
    val edit = mode == "编辑"
    val move = mode == "改期"
    val correct = mode == "更正"
    val extra = mode == "补记"
    var kind by remember { mutableStateOf(r["kind"] ?: "reading") }
    var title by remember { mutableStateOf(r["title"].orEmpty()) }
    var book by remember { mutableStateOf(r["book"].orEmpty()) }
    var exercise by remember { mutableStateOf("散步") }
    var amount by remember { mutableStateOf(r["minutes"] ?: r["target"] ?: "10") }
    var start by remember { mutableStateOf(r["start_page"].orEmpty()) }
    var end by remember { mutableStateOf(r["end_page"].orEmpty()) }
    var distance by remember { mutableStateOf(r["distance"].orEmpty()) }
    var note by remember { mutableStateOf(r["note"].orEmpty()) }
    var date by remember {
        mutableStateOf(
            form.date
                ?: r["occurred_at"]?.localStamp()?.toLocalDate()
                ?: r["date"]?.toLocalDateOrNull()
                ?: if (extra) LocalDate.now() else null
        )
    }
    var time by remember { mutableStateOf(r["time"]) }
    var repeat by remember { mutableStateOf(setOf<Int>()) }
    var finish by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf("") }
    val id = remember { uuid() }
    fun save() {
        val n = amount.toIntOrNull()
        val week = (date ?: page.day).monday().toString()
        if (
            !move &&
                (title.isBlank() ||
                    title.trim().length > 256 ||
                    n == null ||
                    n < 0 ||
                    ((new || edit) && n == 0))
        ) {
            error = "请填写 256 字以内的名称和有效分钟数"
            return
        }
        val event =
            when {
                move ->
                    Triple(
                        "reschedule",
                        r.getValue("id"),
                        json("date" to date?.toString(), "week" to week),
                    )
                edit ->
                    Triple(
                        "occurrence",
                        r.getValue("id"),
                        json("title" to title.trim(), "target" to n),
                    )
                new ->
                    Triple(
                        "plan",
                        id,
                        json(
                            "kind" to kind,
                            "title" to title.trim(),
                            "date" to date?.toString(),
                            "week" to week,
                            "target" to n,
                            "time" to time,
                            "repeatDays" to JSONArray(repeat.sorted()),
                            "book" to if (kind == "reading") book.trim() else "",
                            "exercise" to exercise,
                        ),
                    )
                else -> {
                    val a = start.toIntOrNull()
                    val b = end.toIntOrNull()
                    val km = distance.toDoubleOrNull()
                    if (
                        (start.isNotBlank() && a == null) ||
                            (end.isNotBlank() && b == null) ||
                            (distance.isNotBlank() && km == null) ||
                            !validLog(n!!, a, b, km)
                    ) {
                        error = "请检查分钟、页码和距离"
                        return
                    }
                    val stamp =
                        when {
                            correct ->
                                date!!
                                    .atTime(r.getValue("occurred_at").localStamp().toLocalTime())
                                    .atZone(ZoneId.systemDefault())
                                    .toInstant()
                            extra ->
                                date!!
                                    .atTime(LocalTime.now())
                                    .atZone(ZoneId.systemDefault())
                                    .toInstant()
                            else -> Instant.now()
                        }
                    Triple(
                        "activity",
                        if (correct) r.getValue("id") else id,
                        json(
                            "title" to title.trim(),
                            "kind" to kind,
                            "minutes" to n,
                            "occurrenceId" to if (correct) r["occurrence_id"] else r["id"],
                            "occurredAt" to stamp.toString(),
                            "startPage" to a,
                            "endPage" to b,
                            "distance" to km,
                            "note" to note,
                            "finish" to (finish && !correct && !extra),
                            "correction" to correct,
                        ),
                    )
                }
            }
        model.load { change(event.first, event.second, event.third) }
        close()
    }
    Dialog(close, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            Modifier.widthIn(max = 540.dp).fillMaxWidth().padding(12.dp).imePadding(),
            shape = RoundedCornerShape(18.dp),
        ) {
            Column(
                Modifier.verticalScroll(rememberScrollState()).padding(20.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Heading(if (new) "安排一件事" else "$mode · $title")
                if (new || extra) {
                    Row(
                        Modifier.horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        kinds.forEach { (key, label) ->
                            FilterChip(
                                kind == key,
                                {
                                    kind = key
                                    amount = if (key == "english") "1" else "10"
                                    start = ""
                                    end = ""
                                    distance = ""
                                },
                                { Text(label) },
                            )
                        }
                    }
                }
                if (new || edit || extra)
                    OutlinedTextField(
                        title,
                        { title = it },
                        Modifier.fillMaxWidth(),
                        label = { Text("想做什么") },
                    )
                if (new && kind == "reading")
                    OutlinedTextField(book, { book = it }, label = { Text("书名") })
                if (new && kind == "exercise")
                    OutlinedTextField(exercise, { exercise = it }, label = { Text("运动类型") })
                if (mode == "记录" && kind == "exercise") {
                    var started by remember { mutableLongStateOf(0L) }
                    var elapsed by remember { mutableLongStateOf(0L) }
                    var ticks by remember { mutableLongStateOf(0L) }
                    // 使用单调时钟，切换应用或修改系统时间不影响本次计时。
                    LaunchedEffect(started) {
                        while (started > 0) {
                            ticks = elapsed + android.os.SystemClock.elapsedRealtime() - started
                            amount = (ticks / 60000).coerceAtLeast(1).toString()
                            delay(500)
                        }
                    }
                    TextButton({
                        if (started == 0L) started = android.os.SystemClock.elapsedRealtime()
                        else {
                            elapsed = ticks
                            started = 0
                        }
                    }) {
                        Text(
                            (if (started == 0L) "开始计时" else "暂停计时") +
                                "   ${ticks/60000} 分 ${ticks/1000%60} 秒"
                        )
                    }
                }
                if (!move)
                    OutlinedTextField(
                        amount,
                        { amount = it },
                        label = { Text(if (new || edit) "目标分钟" else "实际分钟") },
                    )
                if (new || move || extra || correct) {
                    TextButton({
                        val d = date ?: page.day
                        DatePickerDialog(
                                context,
                                { _, y, m, day -> date = LocalDate.of(y, m + 1, day) },
                                d.year,
                                d.monthValue - 1,
                                d.dayOfMonth,
                            )
                            .show()
                    }) {
                        Text("日期   ${date ?: "本周待安排"}   ›")
                    }
                    if (!extra && !correct && date != null)
                        TextButton({ date = null }) { Text("暂不指定日期") }
                }
                if (new) {
                    Row {
                        TextButton({
                            TimePickerDialog(
                                    context,
                                    { _, h, m -> time = LocalTime.of(h, m).toString() },
                                    20,
                                    30,
                                    true,
                                )
                                .show()
                        }) {
                            Text(time ?: "选择时间")
                        }
                        if (time != null) TextButton({ time = null }) { Text("清除时间") }
                    }
                    Text("每周重复 · 不选则仅一次")
                    Row(Modifier.horizontalScroll(rememberScrollState())) {
                        (1..7).forEach { day ->
                            FilterChip(
                                day in repeat,
                                { repeat = if (day in repeat) repeat - day else repeat + day },
                                { Text("一二三四五六日"[day - 1].toString()) },
                            )
                        }
                    }
                }
                if (!move && !new && !edit) {
                    if (kind == "reading") {
                        page.pages[book]?.let { Text("上次读到第 $it 页") }
                        OutlinedTextField(start, { start = it }, label = { Text("从第几页开始") })
                        OutlinedTextField(end, { end = it }, label = { Text("读到第几页") })
                    }
                    if (kind == "exercise")
                        OutlinedTextField(distance, { distance = it }, label = { Text("公里（选填）") })
                    OutlinedTextField(note, { note = it }, label = { Text("笔记") })
                    if (!correct && !extra)
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Checkbox(finish, { finish = it })
                            Text("同时完成任务")
                        }
                }
                if (error.isNotBlank()) Text(error, color = MaterialTheme.colorScheme.error)
                Primary(if (new) "放进我的计划" else "保存这次记录") { save() }
                TextButton(close) { Text("取消") }
            }
        }
    }
}
