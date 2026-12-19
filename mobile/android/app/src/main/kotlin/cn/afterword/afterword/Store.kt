package cn.afterword.afterword

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import java.time.*
import java.util.UUID
import org.json.JSONArray
import org.json.JSONObject

typealias Row = Map<String, String>

fun uuid() = UUID.randomUUID().toString()

fun json(vararg pairs: Pair<String, Any?>) =
    JSONObject().apply { pairs.forEach { (key, value) -> put(key, value ?: JSONObject.NULL) } }

fun JSONObject.optional(key: String) = if (isNull(key)) null else getString(key)

fun String.localStamp() =
    runCatching { Instant.parse(this).atZone(ZoneId.systemDefault()).toLocalDateTime() }
        .getOrElse { LocalDateTime.parse(this) }

class Store(context: Context, name: String = "afterword.sqlite") :
    SQLiteOpenHelper(context, context.filesDir.resolve(name).absolutePath, null, 1) {
    override fun onConfigure(db: SQLiteDatabase) = db.setForeignKeyConstraintsEnabled(true)

    override fun onCreate(db: SQLiteDatabase) = schema.forEach { db.execSQL(it) }

    override fun onUpgrade(db: SQLiteDatabase, old: Int, new: Int) = error("未知数据库版本")

    fun rows(sql: String, vararg args: String): List<Row> =
        readableDatabase.rawQuery(sql, arrayOf(*args)).use { c ->
            buildList {
                while (c.moveToNext()) add(
                    buildMap {
                        c.columnNames.forEachIndexed { i, key ->
                            if (!c.isNull(i)) put(key, c.getString(i))
                        }
                    }
                )
            }
        }

    fun sql(query: String, vararg args: Any?) = writableDatabase.execSQL(query, args)

    fun setting(key: String) =
        rows("SELECT value FROM settings WHERE key=?", key).firstOrNull()?.get("value")

    fun set(key: String, value: String) =
        sql("INSERT OR REPLACE INTO settings VALUES(?,?)", key, value)

    fun <T> atomic(action: Store.() -> T): T {
        val db = writableDatabase
        db.beginTransaction()
        try {
            val result = action.invoke(this)
            db.setTransactionSuccessful()
            return result
        } finally {
            db.endTransaction()
        }
    }

    // 原始日期是稳定主键的一部分，改期后回看原周不能再次生成。
    private fun occurrence(id: String, date: String?, week: String) {
        val original = date ?: "unscheduled"
        sql(
            """INSERT OR IGNORE INTO occurrences(id,template_id,original_date,date,week,title,kind,book,exercise,target,time)
            SELECT ?,id,?,?,?,title,kind,book,exercise,target,time FROM templates WHERE id=?""",
            "$id:$original",
            original,
            date,
            week,
            id,
        )
    }

    fun ensure(day: LocalDate) {
        val week = day.monday()
        for (r in rows("SELECT * FROM templates WHERE repeat_days!='[]'")) {
            val days = JSONArray(r["repeat_days"]!!)
            for (i in 0 until days.length()) {
                val date = week.plusDays(days.getInt(i) - 1L).toString()
                if (date >= r.getValue("start_date"))
                    occurrence(r.getValue("id"), date, week.toString())
            }
        }
    }

    fun plans(day: LocalDate): List<Row> {
        ensure(day)
        return rows(
            "SELECT * FROM occurrences WHERE week=? ORDER BY focus DESC,date,COALESCE(time,'99:99'),id",
            day.monday().toString(),
        )
    }

    fun activities(day: LocalDate) =
        rows(
            "SELECT * FROM activities WHERE occurred_at>=? AND occurred_at<? ORDER BY occurred_at DESC",
            day.monday().toString(),
            day.monday().plusWeeks(1).toString(),
        )

    fun lastPage(book: String) =
        rows(
                """SELECT end_page FROM activities a JOIN occurrences o ON a.occurrence_id=o.id
        WHERE o.book=? AND end_page IS NOT NULL ORDER BY occurred_at DESC LIMIT 1""",
                book,
            )
            .firstOrNull()
            ?.get("end_page")

    // 队列和业务写入必须同一事务提交。回放只写本机，不能生成循环上传。
    fun change(type: String, id: String, p: JSONObject, remote: Boolean = false) = atomic {
        val date = p.optional("date")
        val week = p.optional("week")
        if (remote && type in listOf("occurrence", "status", "reschedule", "activity")) {
            val original = (p.optional("occurrenceId") ?: id).substringAfterLast(':')
            original.toLocalDateOrNull()?.let { ensure(it) }
        }
        when (type) {
            "plan" -> {
                val days = p.getJSONArray("repeatDays")
                sql(
                    """INSERT OR IGNORE INTO templates(id,title,kind,book,exercise,target,start_date,repeat_days,time)
                    VALUES(?,?,?,?,?,?,?,?,?)""",
                    id,
                    p.getString("title"),
                    p.getString("kind"),
                    p.optString("book"),
                    p.optString("exercise"),
                    p.getInt("target"),
                    date ?: week,
                    days.toString(),
                    p.optional("time"),
                )
                if (days.length() == 0) occurrence(id, date, requireNotNull(week))
                else ensure(LocalDate.parse(week))
            }
            "status" ->
                sql(
                    "UPDATE occurrences SET status=?,focus=0,version=version+1 WHERE id=?",
                    p.getString("status"),
                    id,
                )
            "reschedule" ->
                sql(
                    "UPDATE occurrences SET date=?,week=?,version=version+1 WHERE id=? AND status='pending'",
                    date,
                    week,
                    id,
                )
            "occurrence" ->
                sql(
                    "UPDATE occurrences SET title=?,target=?,version=version+1 WHERE id=?",
                    p.getString("title"),
                    p.getInt("target"),
                    id,
                )
            "activity" -> {
                val task = p.optional("occurrenceId")
                val stamp = p.getString("occurredAt").localStamp().toString()
                val exists = rows("SELECT id FROM activities WHERE id=?", id).isNotEmpty()
                if (exists && !remote && !p.optBoolean("correction")) return@atomic
                val fields =
                    arrayOf<Any?>(
                        stamp,
                        p.getInt("minutes"),
                        p.optional("startPage"),
                        p.optional("endPage"),
                        p.optional("distance"),
                        p.optString("note"),
                    )
                if (exists)
                    sql(
                        """UPDATE activities SET occurred_at=?,minutes=?,start_page=?,end_page=?,distance=?,note=?,
                    version=version+1 WHERE id=?""",
                        *fields,
                        id,
                    )
                else
                    sql(
                        """INSERT INTO activities(id,occurrence_id,kind,title,occurred_at,minutes,start_page,end_page,distance,note)
                    VALUES(?,?,?,?,?,?,?,?,?,?)""",
                        id,
                        task,
                        p.getString("kind"),
                        p.getString("title"),
                        *fields,
                    )
                if (task != null && p.optBoolean("finish"))
                    sql(
                        "UPDATE occurrences SET status='completed',focus=0,version=version+1 WHERE id=?",
                        task,
                    )
                p.remove("correction")
            }
            "word" -> {
                sql(
                    "INSERT OR IGNORE INTO words VALUES(?,?,?,?,0)",
                    id,
                    p.optString("meaning"),
                    p.getString("sentenceId"),
                    LocalDateTime.now().toString(),
                )
                sql(
                    "UPDATE words SET meaning=?,sentence_id=? WHERE word=?",
                    p.optString("meaning"),
                    p.getString("sentenceId"),
                    id,
                )
            }
            "review" -> {
                if (rows("SELECT id FROM reviews WHERE id=?", id).isNotEmpty()) return@atomic
                val word = p.getString("word")
                val rating = p.getInt("rating")
                val days =
                    interval(
                        rows("SELECT interval_days FROM words WHERE word=?", word)
                            .single()
                            .getValue("interval_days")
                            .toInt(),
                        rating,
                    )
                val now = p.getString("reviewedAt").localStamp()
                val due = if (rating == 0) now.plusMinutes(10) else now.plusDays(days.toLong())
                sql(
                    "INSERT INTO reviews(id,word,rating,reviewed_at,next_due) VALUES(?,?,?,?,?)",
                    id,
                    word,
                    rating,
                    now.toString(),
                    due.toString(),
                )
                sql(
                    "UPDATE words SET due=?,interval_days=? WHERE word=?",
                    due.toString(),
                    days,
                    word,
                )
            }
            "progress" -> {
                val ms = p.getInt("positionMs")
                sql(
                    "INSERT OR REPLACE INTO progress VALUES(?, ?, MAX(?,COALESCE((SELECT furthest_ms FROM progress WHERE article_id=?),0)),?)",
                    id,
                    ms,
                    maxOf(ms, p.optInt("furthestMs")),
                    id,
                    LocalDateTime.now().toString(),
                )
                if (!remote) set("progress-dirty:$id", "1")
            }
            else -> error("未知同步事件")
        }
        if (!remote && type != "progress") enqueue(type, id, p)
    }

    fun enqueue(type: String, id: String, p: JSONObject) =
        sql(
            "INSERT INTO outbox VALUES(?,?,?,?,?)",
            uuid(),
            type,
            id,
            p.toString(),
            LocalDateTime.now().toString(),
        )
}

fun String.toLocalDateOrNull() = runCatching { LocalDate.parse(this) }.getOrNull()
