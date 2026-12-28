package cn.novelforge.app

import android.content.ClipData
import android.content.ClipboardManager
import android.net.Uri
import android.provider.OpenableColumns
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Base64
import android.webkit.JavascriptInterface
import okhttp3.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.RandomAccessFile
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class ForgeBridge(private val app:MainActivity) {
    private val store=Storage(app)
    private val disk=app.filesDir.resolve("library").canonicalFile
    private val databaseThread=Executors.newSingleThreadExecutor()
    private val pool=Executors.newFixedThreadPool(4)
    private val client=OkHttpClient.Builder().retryOnConnectionFailure(false).followRedirects(false).build()
    private val calls=ConcurrentHashMap<Int,Call>()
    private val outputs=ConcurrentHashMap<String,Uri>()
    private val handles=mutableMapOf<Int,Pair<String,RandomAccessFile>>()
    private var sequence=0
    private val clipboard=app.getSystemService(ClipboardManager::class.java)
    @Volatile private var speechReady=false
    private var speech:TextToSpeech?=null
    private val speechWaiters=mutableListOf<Int>()
    private fun file(path:String):File {
        val relative=path.removePrefix("file://").removePrefix("/private/")
        val f=disk.resolve(relative).canonicalFile
        require(f.path.startsWith(disk.path+File.separator));return f
    }
    private fun encode(bytes:ByteArray)=Base64.encodeToString(bytes,Base64.NO_WRAP)
    private fun handle(a:JSONArray)=handles.getValue(a.getInt(0)).second
    @Synchronized @JavascriptInterface fun invoke(method:String,raw:String):String {
        return try {
            val a=JSONArray(raw);val p=a.optString(0)
            val result:Any?=when(method){
                "keyRead" -> store.account(p,null)
                "keyWrite" -> store.account(p,a.getString(1))
                "clipboardGet" -> clipboard.primaryClip?.getItemAt(0)?.text?.toString().orEmpty()
                "clipboardSet" -> {clipboard.setPrimaryClip(ClipData.newPlainText("NovelForge",p));true}
                "exists" -> file(p).exists()
                "mkdir" -> file(p).mkdirs()
                "delete" -> {val f=file(p);require(f.isFile && f.delete());true}
                "size" -> if(a[0] is Number)handle(a).length() else file(p).let{require(it.exists());it.length()}
                "open" -> {
                    val mode=a.getInt(1);val f=file(p)
                    if(mode>0) f.parentFile?.mkdirs()
                    val h=RandomAccessFile(f,if(mode==0)"r" else "rw")
                    if(mode and 4 != 0) h.setLength(0)
                    handles[++sequence]=p to h;sequence
                }
                "seek" -> {handle(a).seek(a.getLong(1));true}
                "read" -> {val buf=ByteArray(a.getInt(1).coerceIn(0,32*1024*1024));val n=handle(a).read(buf);encode(buf.copyOf(n.coerceAtLeast(0)))}
                "write" -> {val buf=Base64.decode(a.getString(1),Base64.DEFAULT);handle(a).write(buf);buf.size}
                "close" -> {
                    val (path,h)=handles.remove(a.getInt(0)) ?: error("文件未打开");h.close()
                    outputs.remove(path)?.let { uri ->
                        val src=file(path);requireNotNull(app.contentResolver.openOutputStream(uri,"wt")).use { out->src.inputStream().use{it.copyTo(out)} };src.delete()
                    };true
                }
                "speak" -> {
                    val engine=requireNotNull(speech);val voice=engine.voices?.firstOrNull{it.name.hashCode()==a.getInt(2)}
                    if(voice!=null)engine.voice=voice else engine.language=java.util.Locale.forLanguageTag(a.getString(3))
                    require(engine.speak(p,TextToSpeech.QUEUE_FLUSH,null,a.getString(1))==TextToSpeech.SUCCESS);true
                }
                "silence" -> speech?.stop()
                else -> error("未知本地操作")
            }
            JSONObject().put("value",result ?: JSONObject.NULL).toString()
        }catch(e:Exception){JSONObject().put("error",e.message ?: method).toString()}
    }
    @JavascriptInterface fun start(id:Int,method:String,raw:String){
        val a=JSONArray(raw)
        if(method=="sql") {
            databaseThread.execute {
                try { app.finishRequest(id, store.sql(a)) }
                catch(e:Exception) { app.finishRequest(id, error=e.message ?: "SQLite") }
            }
            return
        }
        if(method=="pick"){app.choose(id,a);return}
        if(method=="voices"){ app.runOnUiThread { voices(id) };return }
        pool.execute {
            try {
                when(method){
                    "copy" -> {
                        val source=file(a.getString(0))
                        source.copyTo(file(a.getString(1)),true)
                        if (source.parentFile?.parentFile == disk.resolve("imports")) {
                            source.delete()
                            source.parentFile?.delete()
                        }
                        app.finishRequest(id,true)
                    }
                    "http" -> send(id,a.getString(0),a.getJSONObject(1))
                    else -> error("未知操作")
                }
            } catch(e:Exception){app.finishRequest(id,error=if(method=="http")"网络请求失败：${e.javaClass.simpleName}" else e.message ?: "文件操作失败")}
            finally {calls.remove(id)}
        }
    }
    @JavascriptInterface fun cancel(id:Int){calls[id]?.cancel()}
    private fun send(id:Int,url:String,options:JSONObject){
        val b=Request.Builder().url(url);require(b.build().isHttps){"请使用 HTTPS"}
        options.optJSONObject("header")?.let{h->h.keys().forEach{b.header(it,h.getString(it))}}
        if(options.optString("method")=="POST")b.post(options.optString("extraData").toRequestBody("application/json".toMediaType()))
        val call=client.newBuilder().connectTimeout(options.optLong("connectTimeout",15000),TimeUnit.MILLISECONDS)
            .readTimeout(options.optLong("readTimeout",120000),TimeUnit.MILLISECONDS).build().newCall(b.build())
        calls[id]=call
        call.execute().use { response ->
            val input=requireNotNull(response.body).byteStream();val buffer=ByteArray(49152)
            val limit=options.optInt("maxLimit",32*1024*1024).coerceIn(1,64*1024*1024)
            var total=0
            app.dispatch("window.__status($id,${response.code})")
            while(true){val n=input.read(buffer);if(n<0)break;total+=n;require(total<=limit)
                app.dispatch("window.__chunk($id,'${encode(buffer.copyOf(n))}')")}
            app.finishRequest(id,response.code)
        }
    }
    private fun voices(id:Int){
        if(speechReady){ sendVoices(id);return }
        speechWaiters.add(id);if(speech!=null)return
        speech=TextToSpeech(app){status->app.runOnUiThread {
            speechReady=status==TextToSpeech.SUCCESS
            speech?.setOnUtteranceProgressListener(object:UtteranceProgressListener(){
                override fun onStart(id:String)=event(id,"onStart")
                override fun onDone(id:String)=event(id,"onComplete")
                @Deprecated("TTS callback") override fun onError(id:String)=event(id,"onError")
                private fun event(id:String,name:String){app.dispatch("window.__voice('$name',${JSONObject.quote(id)})")}
            })
            speechWaiters.forEach { if(speechReady)sendVoices(it) else app.finishRequest(it,error="请安装或启用系统朗读引擎") }
            speechWaiters.clear();if(!speechReady){speech?.shutdown();speech=null}
        }}
    }
    private fun sendVoices(id:Int){
        val list=JSONArray();speech?.voices?.forEach {v->list.put(JSONObject().put("language",v.locale.toLanguageTag()).put("description",v.name)
            .put("online",if(v.isNetworkConnectionRequired)2 else 1).put("person",v.name.hashCode()))};app.finishRequest(id,list)
    }
    fun documents(id:Int,uris:List<Uri>,saving:Boolean){
        pool.execute {
            try {
                val paths=JSONArray()
                for(uri in uris){
                    require(uri.scheme=="content")
                    val name=app.contentResolver.query(uri,arrayOf(OpenableColumns.DISPLAY_NAME),null,null,null)?.use { if(it.moveToFirst())it.getString(0) else null }
                    val path="/private/${if(saving)"out" else "imports"}/${UUID.randomUUID()}/${File(name ?: "document").name}"
                    val target=file(path);target.parentFile?.mkdirs()
                    if(saving)outputs[path]=uri else requireNotNull(app.contentResolver.openInputStream(uri)).use { input->target.outputStream().use{input.copyTo(it)} }
                    paths.put(path)
                };app.finishRequest(id,paths)
            }catch(e:Exception){app.finishRequest(id,error="文档读取失败：${e.message}")}
        }
    }
    @Synchronized fun close(){
        client.dispatcher.cancelAll();pool.shutdownNow();speech?.shutdown();handles.values.forEach{it.second.close()}
        databaseThread.execute { store.close() }
        databaseThread.shutdown()
    }
}
