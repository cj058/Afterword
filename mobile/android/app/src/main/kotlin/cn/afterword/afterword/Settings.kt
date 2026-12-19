package cn.afterword.afterword

import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.core.app.NotificationManagerCompat
import coil.compose.AsyncImage
import java.io.File
import java.net.URL
import java.time.*
import javax.net.ssl.HttpsURLConnection
import kotlinx.coroutines.*
import org.json.JSONObject

@Composable
fun Settings(page: Page, model: JournalModel, back: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var code by remember { mutableStateOf("") }
    var gallery by remember { mutableStateOf(false) }
    var preview by remember { mutableStateOf<File?>(null) }
    val request =
        rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { allowed ->
            model.load { set("reminders", allowed.toString()) }
            if (!allowed) model.message = "通知权限未开启"
        }
    val photo =
        rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
            if (uri != null)
                scope.launch {
                    try {
                        preview =
                            withContext(Dispatchers.IO) {
                                val file = File.createTempFile("photo-", ".img", context.cacheDir)
                                context.contentResolver.openInputStream(uri)!!.use { input ->
                                    file.outputStream().use { input.copyTo(it) }
                                }
                                file
                            }
                    } catch (_: Exception) {
                        model.message = "无法读取照片"
                    }
                }
        }
    preview?.let { file ->
        Dialog({ preview = null }) {
            Surface(shape = RoundedCornerShape(16.dp)) {
                Column(Modifier.padding(16.dp)) {
                    AsyncImage(
                        file,
                        "壁纸预览",
                        Modifier.fillMaxWidth().height(320.dp),
                        contentScale = ContentScale.Crop,
                    )
                    Primary("应用壁纸") {
                        model.load {
                            val target = context.filesDir.resolve("wallpaper-" + uuid())
                            file.copyTo(target)
                            set("wallpaper", target.absolutePath)
                        }
                        preview = null
                    }
                    TextButton({ preview = null }) { Text("取消") }
                }
            }
        }
    }
    if (gallery) {
        androidx.activity.compose.BackHandler { gallery = false }
        Gallery({ preview = it }) { gallery = false }
        return
    }
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(22.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        TextButton(back) { Text("‹ 返回今日") }
        Heading("偏好与外观")
        Row(Modifier.horizontalScroll(rememberScrollState())) {
            mapOf("paper" to "暖纸", "night" to "夜读", "forest" to "松林").forEach { (key, name) ->
                FilterChip(
                    (page.settings["theme"] ?: "paper") == key,
                    { model.load { set("theme", key) } },
                    { Text(name) },
                )
            }
        }
        TextButton({ photo.launch("image/*") }) { Text("从相册选择") }
        TextButton({ gallery = true }) { Text("Wallhaven · 在线图库与已下载") }
        if (!page.settings["wallpaper"].isNullOrEmpty()) {
            var visibility by remember {
                mutableFloatStateOf(page.settings["wallpaperVisibility"]?.toFloatOrNull() ?: .25f)
            }
            Text("壁纸可见度 ${(visibility*100).toInt()}%")
            Slider(
                visibility,
                { visibility = it },
                onValueChangeFinished = {
                    model.load { set("wallpaperVisibility", visibility.toString()) }
                },
            )
            TextButton({ model.load { set("wallpaper", "") } }) { Text("恢复纯色背景") }
        }
        HorizontalDivider()
        Heading("提醒")
        for ((key, label) in
            mapOf("reminders" to "计划的本地提醒", "daily-listening" to "每日听一小段 · 20:30")) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(label, Modifier.weight(1f))
                Switch(
                    page.settings[key] == "true",
                    { on ->
                        if (on && key == "reminders" && Build.VERSION.SDK_INT >= 33)
                            request.launch(android.Manifest.permission.POST_NOTIFICATIONS)
                        else model.load { set(key, on.toString()) }
                    },
                    enabled = key == "reminders" || page.settings["reminders"] == "true",
                )
            }
        }
        Text("22:00—08:00 免打扰。系统可能延迟送达。")
        if (!NotificationManagerCompat.from(context).areNotificationsEnabled())
            TextButton({
                context.startActivity(
                    Intent(
                        android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.parse("package:" + context.packageName),
                    )
                )
            }) {
                Text("打开系统通知设置")
            }
        HorizontalDivider()
        if (BuildConfig.API.isNotEmpty()) {
            if (BuildConfig.ACCOUNTS) {
                var account by remember { mutableStateOf("") }
                var password by remember { mutableStateOf("") }
                var register by remember { mutableStateOf(false) }
                Heading("账号同步")
                Text(model.syncStatus)
                OutlinedTextField(account, { account = it }, label = { Text("账号") })
                OutlinedTextField(
                    password,
                    { password = it },
                    label = { Text("密码") },
                    visualTransformation = PasswordVisualTransformation(),
                )
                FilterChip(register, { register = !register }, { Text("注册新账号") })
                if (register)
                    OutlinedTextField(
                        code,
                        { code = it },
                        label = { Text("邀请码") },
                        visualTransformation = PasswordVisualTransformation(),
                    )
                Primary(
                    if (register) "注册并同步" else "登录并同步",
                    !model.busy && account.isNotBlank() && password.isNotBlank(),
                ) {
                    model.sync("", account.trim(), password, if (register) code.trim() else null)
                    password = ""
                    code = ""
                    register = false
                }
            } else {
                Heading("个人云同步")
                Text(model.syncStatus)
                OutlinedTextField(
                    code,
                    { code = it },
                    label = { Text("设备绑定码（首次绑定或重新授权）") },
                    visualTransformation = PasswordVisualTransformation(),
                )
                Primary("绑定并同步", !model.busy) {
                    model.sync(code.trim())
                    code = ""
                }
            }
        } else Text("离线模式 · 计划、记录和学习进度保存在本机")
    }
}

private fun connect(url: String, key: String = ""): HttpsURLConnection {
    val con = URL(url).openConnection() as HttpsURLConnection
    con.instanceFollowRedirects = false
    con.connectTimeout = 10000
    con.readTimeout = 20000
    if (key.isNotBlank()) con.setRequestProperty("X-API-Key", key)
    return con
}

private fun download(dir: File, url: String): File {
    // 服务端返回的路径同样需要校验，避免任意文件写入。
    require(
        Regex("https://w[.]wallhaven[.]cc/full/[a-z0-9]+/wallhaven-[a-z0-9]+[.](jpg|png|webp)")
            .matches(url)
    )
    dir.mkdirs()
    val file = dir.resolve(url.substringAfterLast('/'))
    if (file.exists()) return file
    val temp = File.createTempFile("wall", ".part", dir)
    val con = connect(url)
    try {
        check(con.responseCode == 200)
        con.inputStream.use { input ->
            temp.outputStream().use { output ->
                val buffer = ByteArray(16384)
                var total = 0
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    total += count
                    check(total <= 32 * 1024 * 1024)
                    output.write(buffer, 0, count)
                }
            }
        }
        check(temp.renameTo(file))
        return file
    } finally {
        con.disconnect()
        temp.delete()
    }
}

@Composable
fun Gallery(preview: (File) -> Unit, back: () -> Unit) {
    val context = LocalContext.current
    val folder = context.filesDir.resolve("wallhaven")
    val scope = rememberCoroutineScope()
    var term by remember { mutableStateOf("") }
    var sort by remember { mutableStateOf("toplist") }
    var ratio by remember { mutableStateOf("") }
    var items by remember { mutableStateOf(emptyList<Pair<String, String>>()) }
    var local by remember { mutableStateOf(emptyList<File>()) }
    var status by remember { mutableStateOf("") }
    var user by remember { mutableStateOf("") }
    var key by remember { mutableStateOf("") }
    var collections by remember { mutableStateOf(emptyList<Pair<String, String>>()) }
    var page by remember { mutableIntStateOf(1) }
    var purity by remember { mutableIntStateOf(4) }
    var category by remember { mutableIntStateOf(7) }
    var busy by remember { mutableStateOf(false) }
    fun run(action: suspend () -> Unit) {
        if (busy) return
        busy = true
        scope.launch {
            try {
                status = "加载中…"
                action()
                status = ""
            } catch (_: Exception) {
                status = "加载失败，请检查网络、账号或图片大小"
            } finally {
                busy = false
            }
        }
    }
    fun search(collection: String? = null) = run {
        val results =
            withContext(Dispatchers.IO) {
                val prefs = vault(context)
                val mask = purity.toString(2).padStart(3, '0')
                val path =
                    when (collection) {
                        null ->
                            "search?q=${Uri.encode(term)}&sorting=$sort&categories=${category.toString(2).padStart(3,'0')}&ratios=$ratio&page=$page&purity=$mask"
                        "" -> "collections"
                        else ->
                            "collections/${Uri.encode(prefs.getString("user",""))}/${Uri.encode(collection)}?purity=$mask"
                    }
                val con =
                    connect(
                        "https://wallhaven.cc/api/v1/$path",
                        if (collection == null && purity and 1 == 0) ""
                        else prefs.getString("wall-key", "").orEmpty(),
                    )
                try {
                    val data =
                        JSONObject(con.inputStream.bufferedReader().use { it.readText() })
                            .getJSONArray("data")
                    (0 until data.length()).mapNotNull {
                        val r = data.getJSONObject(it)
                        if (collection == "") r.getString("label") to r.getString("id")
                        else if (
                            ((mapOf("sfw" to 4, "sketchy" to 2, "nsfw" to 1)[r.optString("purity")]
                                ?: 0) and purity) != 0 &&
                                r.getJSONObject("thumbs")
                                    .getString("small")
                                    .startsWith("https://th.wallhaven.cc/")
                        )
                            r.getJSONObject("thumbs").getString("small") to r.getString("path")
                        else null
                    }
                } finally {
                    con.disconnect()
                }
            }
        local = emptyList()
        if (collection == "") {
            collections = results
            items = emptyList()
        } else {
            items = results
            collections = emptyList()
        }
    }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(18.dp)) {
        TextButton(back) { Text("‹ 返回偏好") }
        Heading("Wallhaven")
        OutlinedTextField(term, { term = it }, label = { Text("搜索壁纸") })
        Row(Modifier.horizontalScroll(rememberScrollState())) {
            mapOf("toplist" to "热门", "date_added" to "最新", "random" to "随机").forEach { (v, n) ->
                FilterChip(sort == v, { sort = v }, { Text(n) })
            }
            FilterChip(ratio != "", { ratio = if (ratio == "") "9x16" else "" }, { Text("9:16") })
        }
        Row(Modifier.horizontalScroll(rememberScrollState())) {
            mapOf(4 to "综合", 2 to "动漫", 1 to "人物").forEach { (bit, n) ->
                FilterChip(
                    category and bit != 0,
                    { if (category != bit) category = category xor bit },
                    { Text(n) },
                )
            }
        }
        Row(Modifier.horizontalScroll(rememberScrollState())) {
            mapOf(4 to "SFW", 2 to "Sketchy", 1 to "NSFW").forEach { (bit, n) ->
                FilterChip(
                    purity and bit != 0,
                    { if (purity != bit) purity = purity xor bit },
                    { Text(n) },
                )
            }
        }
        Row(Modifier.horizontalScroll(rememberScrollState())) {
            TextButton({
                page = 1
                search()
            }) {
                Text("搜索")
            }
            TextButton({
                page++
                search()
            }) {
                Text("下一页")
            }
            TextButton({
                items = emptyList()
                collections = emptyList()
                local =
                    folder
                        .listFiles()
                        ?.filter { it.extension in listOf("jpg", "png", "webp") }
                        .orEmpty()
            }) {
                Text("已下载")
            }
        }
        OutlinedTextField(user, { user = it }, label = { Text("Wallhaven 用户名") })
        OutlinedTextField(
            key,
            { key = it },
            label = { Text("API Key") },
            visualTransformation = PasswordVisualTransformation(),
        )
        Row {
            TextButton({
                if (key.isNotBlank())
                    vault(context).edit().putString("user", user).putString("wall-key", key).apply()
                key = ""
                search("")
            }) {
                Text("查看收藏")
            }
            TextButton({
                vault(context).edit().remove("user").remove("wall-key").apply()
                key = ""
                user = ""
            }) {
                Text("解绑")
            }
        }
        Text(status)
        collections.forEach { (name, id) -> TextButton({ search(id) }) { Text(name) } }
        items.forEach { (thumb, url) ->
            AsyncImage(
                thumb,
                "下载并预览",
                Modifier.fillMaxWidth().height(190.dp).clickable {
                    run { preview(withContext(Dispatchers.IO) { download(folder, url) }) }
                },
            )
        }
        local.forEach { f ->
            AsyncImage(f, "预览", Modifier.fillMaxWidth().height(190.dp).clickable { preview(f) })
        }
    }
}
