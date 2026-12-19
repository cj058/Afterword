package cn.afterword.afterword

import android.content.Context
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import java.net.URL
import java.security.SecureRandom
import java.time.ZoneId
import javax.net.ssl.HttpsURLConnection
import org.json.*

@Suppress("DEPRECATION")
fun vault(context: Context) =
    EncryptedSharedPreferences.create(
        context,
        "native-vault",
        MasterKey.Builder(context).setKeyScheme(MasterKey.KeyScheme.AES256_GCM).build(),
        EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
        EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
    )

class Cloud(private val db: Store, private val context: Context) {
    private val origin = BuildConfig.API
    private var token: String? = null

    private fun call(path: String, body: Any? = null, invite: String? = null): String {
        val con = URL("$origin/api/$path").openConnection() as HttpsURLConnection
        try {
            con.instanceFollowRedirects = false
            con.connectTimeout = 12000
            con.readTimeout = 20000
            // 邀请码只能交给注册接口，不能随同步请求外发。
            if (path == "auth/register" && !invite.isNullOrBlank())
                con.setRequestProperty("X-Afterword-Invite", invite)
            token?.let { con.setRequestProperty("Authorization", "Bearer $it") }
            if (body != null) {
                con.doOutput = true
                con.setRequestProperty("Content-Type", "application/json")
                con.outputStream.use { it.write(body.toString().toByteArray()) }
            }
            check(con.responseCode in 200..299) { "云端请求失败" }
            return con.inputStream.bufferedReader().use { it.readText() }
        } finally {
            con.disconnect()
        }
    }

    private fun key(type: String, id: String) =
        "sync-version:" +
            (if (type == "status" || type == "reschedule") "occurrence" else type) +
            ":$id"

    private fun version(key: String) = db.setting(key)?.toLong() ?: 0L

    fun sync(
        code: String,
        account: String = "",
        password: String = "",
        invite: String? = null,
    ): String {
        if (BuildConfig.ACCOUNTS) {
            val login = json("name" to account, "password" to password)
            if (invite != null) call("auth/register", login, invite)
            return transfer(login)
        }
        val prefs = vault(context)
        val slot = "device:$origin"
        var secret = prefs.getString(slot, null)
        if (secret == null) {
            if (code.isBlank()) return "请先输入设备绑定码"
            secret =
                ByteArray(32)
                    .also { SecureRandom().nextBytes(it) }
                    .joinToString("") { "%02x".format(it) }
            // 先落盘，避免绑定成功后断网丢失设备凭据。
            check(prefs.edit().putString(slot, secret).commit())
        }
        val login =
            json(
                "name" to "admin",
                "password" to "",
                "deviceKey" to secret,
                "pairCode" to code.ifBlank { null },
            )
        return transfer(login)
    }

    private fun transfer(login: JSONObject): String {
        token = JSONObject(call("auth/login", login)).getString("accessToken")
        val owner = origin + "/" + JSONObject(call("me")).getString("id")
        db.atomic {
            check(setting("sync-owner")?.let { it == owner } != false)
            set("sync-owner", owner)
            for (r in rows("SELECT * FROM progress")) {
                val id = r.getValue("article_id")
                if (setting("progress-dirty:$id") == "1") {
                    enqueue(
                        "progress",
                        id,
                        json(
                            "positionMs" to r.getValue("position_ms").toInt(),
                            "furthestMs" to r.getValue("furthest_ms").toInt(),
                        ),
                    )
                    set("progress-dirty:$id", "0")
                }
            }
        }
        // 依提交顺序上传，服务器确认后才能删除。超时重试沿用事件 ID。
        for (r in db.rows("SELECT * FROM outbox ORDER BY rowid")) {
            val id = r.getValue("entity_id")
            val type = r.getValue("entity")
            val k = key(type, id)
            val p = JSONObject(r.getValue("payload"))
            for (field in listOf("occurredAt", "reviewedAt")) p.optional(field)?.let {
                if (!it.endsWith("Z"))
                    p.put(
                        field,
                        it.localStamp().atZone(ZoneId.systemDefault()).toInstant().toString(),
                    )
            }
            val event =
                json(
                    "id" to r["id"],
                    "entity" to type,
                    "entityId" to id,
                    "payload" to p,
                    "baseVersion" to version(k),
                )
            val result = JSONArray(call("sync/push", JSONArray().put(event))).getJSONObject(0)
            if (
                result.getString("id") != r["id"] ||
                    result.getString("status") !in listOf("accepted", "duplicate")
            )
                return "同步冲突，已保留本地修改"
            db.atomic {
                set(k, result.getLong("version").toString())
                sql("DELETE FROM outbox WHERE id=?", r["id"])
            }
        }
        do {
            val cursor = version("sync-cursor")
            val page = JSONObject(call("sync/pull?cursor=$cursor&limit=50"))
            // 用户在网络等待期间可能新增记录。此时回滚整页，避免覆盖本地版本。
            db.atomic {
                check(
                    rows(
                            "SELECT 1 FROM outbox UNION ALL SELECT 1 FROM settings WHERE key LIKE 'progress-dirty:%' AND value='1' LIMIT 1"
                        )
                        .isEmpty()
                )
                val items = page.getJSONArray("items")
                for (i in 0 until items.length()) {
                    val item = items.getJSONObject(i)
                    val id = item.getString("entityId")
                    val type = item.getString("entity")
                    val k = key(type, id)
                    val v = item.getLong("version")
                    if (v <= version(k)) continue
                    change(type, id, item.getJSONObject("payload"), true)
                    set(k, v.toString())
                }
                set("sync-cursor", page.getLong("nextCursor").toString())
            }
        } while (page.optBoolean("hasMore"))
        return "已同步"
    }
}
