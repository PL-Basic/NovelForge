package cn.novelforge.app

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.view.WindowInsets
import android.view.View
import android.webkit.*
import androidx.webkit.WebViewAssetLoader
import java.io.ByteArrayInputStream
import org.json.JSONArray
import org.json.JSONObject

class MainActivity : Activity() {
    private lateinit var view: WebView
    private lateinit var bridge: ForgeBridge
    private val origin = "https://appassets.androidplatform.net"
    private var pickerId: Int? = null
    private var saving = false

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        view = WebView(this)
        view.importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
        setContentView(view)
        window.setBackgroundDrawableResource(android.R.color.black)
        if (android.os.Build.VERSION.SDK_INT < 35) {
            window.statusBarColor = android.graphics.Color.rgb(40,84,71)
        }
        if (android.os.Build.VERSION.SDK_INT >= 35) {
            view.setOnApplyWindowInsetsListener { v, insets ->
                val p = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.ime() or WindowInsets.Type.displayCutout())
                v.setPadding(p.left,p.top,p.right,p.bottom); WindowInsets.CONSUMED
            }
        }
        val assets = WebViewAssetLoader.Builder()
            .addPathHandler("/app/",WebViewAssetLoader.AssetsPathHandler(this))
            .addPathHandler("/private/", WebViewAssetLoader.InternalStoragePathHandler(this,filesDir.resolve("library").apply{mkdirs()}))
            .build()
        view.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = true
            override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest): WebResourceResponse {
                val url=request.url
                if (url.scheme=="https" && url.authority=="appassets.androidplatform.net" &&
                    (!request.isForMainFrame || url.path=="/app/index.html")) {
                    assets.shouldInterceptRequest(url)?.let { return it }
                }
                return WebResourceResponse("text/plain","utf-8",403,"Blocked", emptyMap(),ByteArrayInputStream(byteArrayOf()))
            }
        }
        view.settings.apply {
            javaScriptEnabled=true; domStorageEnabled=true; allowFileAccess=false;allowContentAccess=false
            mixedContentMode=WebSettings.MIXED_CONTENT_NEVER_ALLOW
        }
        bridge=ForgeBridge(this)
        view.addJavascriptInterface(bridge,"Forge")
        if (android.os.Build.VERSION.SDK_INT >= 33) {
            onBackInvokedDispatcher.registerOnBackInvokedCallback(
                android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT
            ) { navigateBack() }
        }
        view.loadUrl("$origin/app/index.html")
    }
    fun dispatch(js:String) { view.post { if(!isDestroyed && !isFinishing) view.evaluateJavascript(js,null) } }
    fun finishRequest(id:Int,value:Any?=null,error:String?=null) {
        val response=JSONObject().put("value",value ?: JSONObject.NULL).put("error",error)
        dispatch("window.__finish($id,$response)")
    }
    fun choose(id:Int,args:JSONArray) = runOnUiThread {
        if(pickerId!=null) return@runOnUiThread finishRequest(id,error="请先完成当前选择")
        saving=args.getBoolean(0)
        val intent=Intent(if(saving) Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE); type=args.getString(1)
            if(saving)putExtra(Intent.EXTRA_TITLE,args.optString(2)) else putExtra(Intent.EXTRA_ALLOW_MULTIPLE,args.optInt(3)>1)
        }
        pickerId=id
        try { startActivityForResult(intent,101) } catch(e:Exception){ pickerId=null;finishRequest(id,error="无法打开文件选择器") }
    }
    @Deprecated("Android document provider")
    override fun onActivityResult(code:Int,result:Int,data:Intent?) {
        super.onActivityResult(code,result,data)
        if(code!=101)return
        val id=pickerId ?: return;pickerId=null
        val uris=mutableListOf<Uri>()
        if(result==RESULT_OK) {
            data?.data?.let { uris.add(it) }
            data?.clipData?.let { clip -> for(i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let{uris.add(it)} }
        }
        bridge.documents(id,uris.distinct(),saving)
    }
    @Deprecated("Handled by page stack")
    override fun onBackPressed() = navigateBack()
    private fun navigateBack() {
        view.evaluateJavascript("window.__back?.()") { if(it!="true") moveTaskToBack(true) }
    }
    override fun onDestroy() {
        view.removeJavascriptInterface("Forge");bridge.close(); view.destroy();super.onDestroy()
    }
}
