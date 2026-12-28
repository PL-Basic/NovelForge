package cn.novelforge.app

import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteCursor
import android.database.sqlite.SQLiteProgram
import android.database.sqlite.SQLiteDatabase
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Calls arrive serially on the dedicated database thread; Android transaction sessions are thread-local. */
class Storage(private val app:Context) {
    private val databases=mutableMapOf<String,SQLiteDatabase>()
    private val prefs=app.getSharedPreferences("accounts",Context.MODE_PRIVATE)
    private val key by lazy {
        val alias="novelforge.private.v1"
        val store=KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias,null) as? SecretKey) ?: KeyGenerator.getInstance("AES","AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias,KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build());generateKey()
        }
    }
    fun account(name:String, value:String?):String {
        val cipher=Cipher.getInstance("AES/GCM/NoPadding")
        if(value==null) {
            val data=Base64.decode(prefs.getString(name,null) ?: return "",Base64.NO_WRAP)
            cipher.init(Cipher.DECRYPT_MODE,key,GCMParameterSpec(128,data.copyOfRange(0,12)))
            cipher.updateAAD(name.toByteArray());return String(cipher.doFinal(data,12,data.size-12),Charsets.UTF_8)
        }
        if(value.isEmpty()){check(prefs.edit().remove(name).commit());return ""}
        cipher.init(Cipher.ENCRYPT_MODE,key);cipher.updateAAD(name.toByteArray())
        val data=cipher.iv+cipher.doFinal(value.toByteArray())
        check(prefs.edit().putString(name,Base64.encodeToString(data,Base64.NO_WRAP)).commit());return ""
    }
    private fun SQLiteProgram.bindValues(args: JSONArray) {
        for(i in 0 until args.length()) when(val arg=args.get(i)) {
            JSONObject.NULL -> bindNull(i+1)
            is Float,is Double -> bindDouble(i+1,(arg as Number).toDouble())
            is Number -> bindLong(i+1,arg.toLong())
            is Boolean -> bindLong(i+1,if(arg)1L else 0L)
            else -> bindString(i+1,arg.toString())
        }
    }
    @Synchronized fun sql(a:JSONArray):Any {
        val name=a.getString(0);require(name.matches(Regex("[a-zA-Z0-9_.-]+")) && name!="..")
        val db=databases.getOrPut(name){ app.openOrCreateDatabase(name,Context.MODE_PRIVATE,null) }
        val op=a.getString(1);val sql=a.optString(2);val args=a.optJSONArray(3) ?: JSONArray()
        return when(op){
            "begin" -> {db.beginTransactionNonExclusive();true}
            "commit" -> { db.setTransactionSuccessful();db.endTransaction();true }
            "rollback" -> { if(db.inTransaction())db.endTransaction();true }
            "query" -> db.rawQueryWithFactory({ _, driver, table, query ->
                query.bindValues(args)
                SQLiteCursor(driver, table, query)
            }, sql, emptyArray(), "").use { c ->
                val rows=JSONArray()
                while(c.moveToNext()) {
                    val row=JSONArray()
                    for(i in 0 until c.columnCount)row.put(when(c.getType(i)){
                        Cursor.FIELD_TYPE_INTEGER -> c.getLong(i)
                        Cursor.FIELD_TYPE_FLOAT -> c.getDouble(i)
                        Cursor.FIELD_TYPE_NULL -> JSONObject.NULL
                        Cursor.FIELD_TYPE_BLOB -> Base64.encodeToString(c.getBlob(i),Base64.NO_WRAP)
                        else -> c.getString(i)
                    })
                    rows.put(row)
                }
                JSONObject().put("columns",JSONArray(c.columnNames.toList())).put("rows",rows)
            }
            else -> db.compileStatement(sql).use { q ->
                q.bindValues(args)
                when(sql.trimStart().takeWhile{it.isLetter()}.uppercase()){
                    "INSERT","REPLACE" -> q.executeInsert()
                    "DELETE","UPDATE" -> q.executeUpdateDelete()
                    "SELECT" -> q.simpleQueryForLong()
                    else -> {q.execute();0}
                }
            }
        }
    }
    @Synchronized fun close(){ databases.values.forEach{it.close()};databases.clear() }
}
