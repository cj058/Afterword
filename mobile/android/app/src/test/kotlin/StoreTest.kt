package cn.afterword.afterword

import java.time.LocalDate
import org.json.JSONArray
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class StoreTest {
    private val day = LocalDate.now()
    private val name = uuid() + ".sqlite"

    private fun open() = Store(RuntimeEnvironment.getApplication(), name)

    private fun plan() =
        json(
            "title" to "读书",
            "kind" to "reading",
            "book" to "测试书",
            "target" to 10,
            "week" to day.monday().toString(),
            "date" to day.toString(),
            "repeatDays" to JSONArray().put(day.dayOfWeek.value),
        )

    @Test
    fun openLegacyFileWithoutRebuilding() {
        // 固定旧客户端的建表语句，验证升级时不会走新库初始化。
        val file = RuntimeEnvironment.getApplication().filesDir.resolve(name)
        android.database.sqlite.SQLiteDatabase.openOrCreateDatabase(file, null).use { db ->
            val ddl =
                javaClass.getResourceAsStream("/v1.sql")!!.bufferedReader().use { it.readText() }
            ddl.split(';').filter { it.isNotBlank() }.forEach { db.execSQL(it.trim()) }
            db.execSQL(
                "INSERT INTO templates VALUES('p','读书','reading','测试书','',10,'2026-11-29','[]',NULL,1)"
            )
            db.execSQL(
                "INSERT INTO occurrences VALUES('p:2026-11-29','p','2026-11-29','2026-11-29','2026-11-23','读书','reading','测试书','',10,NULL,'completed',0,1)"
            )
            db.execSQL(
                "INSERT INTO activities VALUES('a','p:2026-11-29','reading','读书','2026-11-29T20:00:00.000',10,NULL,38,NULL,'',1)"
            )
            db.execSQL(
                "INSERT INTO outbox VALUES('e','activity','a','{}','2026-11-29T20:00:00.000')"
            )
            db.version = 1
        }
        open().use { db ->
            assertEquals("38", db.lastPage("测试书"))
            assertEquals("completed", db.plans(LocalDate.parse("2026-11-29")).single()["status"])
            assertEquals("e", db.rows("SELECT * FROM outbox").single()["id"])
        }
    }

    @Test
    fun reopenAndRetry() {
        open().use { db ->
            db.change("plan", "p", plan())
            val task = db.plans(day).single()
            val event = activity(task, 10).put("endPage", 38)
            repeat(2) { db.change("activity", "a", event) }
        }
        open().use { db ->
            assertEquals("38", db.lastPage("测试书"))
            assertEquals("completed", db.plans(day).single()["status"])
            assertEquals("10", db.activities(day).single()["minutes"])
            assertEquals(2, db.rows("SELECT * FROM outbox").size)
        }
    }

    @Test
    fun replayAndReschedule() {
        open().use { db ->
            db.change("plan", "p", plan(), true)
            val next = day.plusWeeks(1)
            db.change(
                "reschedule",
                "p:$day",
                json("date" to next.toString(), "week" to next.monday().toString()),
                true,
            )
            assertTrue(db.plans(day).isEmpty())
            assertEquals(2, db.plans(next).size)
            assertTrue(db.rows("SELECT * FROM outbox").isEmpty())
        }
    }

    @Test
    fun businessChangeAndOutboxRollBackTogether() {
        open().use { db ->
            runCatching {
                db.atomic {
                    change("plan", "p", plan())
                    error("模拟中断")
                }
            }
            assertTrue(db.plans(day).isEmpty())
            assertTrue(db.rows("SELECT * FROM outbox").isEmpty())
        }
    }
}
