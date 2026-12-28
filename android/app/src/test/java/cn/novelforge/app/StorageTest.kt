package cn.novelforge.app

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.SQLiteMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [30])
@SQLiteMode(SQLiteMode.Mode.NATIVE)
class StorageTest {
    @Test fun typedQueriesAndRollbackSurviveReopen() {
        val context = RuntimeEnvironment.getApplication()
        val db = Storage(context)
        fun sql(op: String, text: String = "", vararg args: Any) = db.sql(
            JSONArray().put("acceptance.db").put(op).put(text).put(JSONArray(args.toList()))
        )
        try {
            sql("exec", "CREATE TABLE book(id INTEGER PRIMARY KEY, title TEXT)")
            sql("exec", "INSERT INTO book(title) VALUES(?)", "长安")
            sql("begin")
            sql("exec", "DELETE FROM book")
            sql("rollback")
            db.close()
            val result = sql("query", "SELECT title, ? IS NULL, typeof(?), typeof(?) FROM book WHERE id=?",
                JSONObject.NULL, 1, 0.5, 1) as JSONObject
            assertEquals("[\"长安\",1,\"integer\",\"real\"]", result.getJSONArray("rows").getJSONArray(0).toString())
        } finally {
            db.close()
            context.deleteDatabase("acceptance.db")
        }
    }
}
