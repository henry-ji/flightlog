package com.henryji.flightlog.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import com.henryji.flightlog.core.*
import okhttp3.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.*
import java.security.KeyStore
import java.time.Instant
import java.time.temporal.ChronoUnit
import java.util.Base64
import java.util.concurrent.TimeUnit
import javax.crypto.*
import javax.crypto.spec.GCMParameterSpec

class Vault(context: Context) {
    private val prefs=context.getSharedPreferences("services",Context.MODE_PRIVATE)
    private val key by lazy {
        val alias="flightlog.android.credentials"
        val ks=KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(alias,null) as? SecretKey) ?: KeyGenerator.getInstance("AES","AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias,KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes("GCM").setEncryptionPaddings("NoPadding").build())
            generateKey()
        }
    }
    fun read(name:String):String {
        val bytes=Base64.getDecoder().decode(prefs.getString(name,null) ?: return "")
        return Cipher.getInstance("AES/GCM/NoPadding").run {
            init(Cipher.DECRYPT_MODE,key,GCMParameterSpec(128,bytes,0,12))
            updateAAD(name.toByteArray())
            String(doFinal(bytes,12,bytes.size-12))
        }
    }
    fun save(vararg values:Pair<String,String>) {
        val edit=prefs.edit()
        for ((name,value) in values) {
            if(value.isBlank()) edit.remove(name)
            else Cipher.getInstance("AES/GCM/NoPadding").run {
                init(Cipher.ENCRYPT_MODE,key)
                updateAAD(name.toByteArray())
                edit.putString(name,Base64.getEncoder().encodeToString(iv+doFinal(value.trim().toByteArray())))
            }
        }
        check(edit.commit()) { "凭据保存失败" }
    }
}

data class Reply(val code:Int,val text:String,val headers:Headers) {
    fun obj()=JSONObject(text)
    fun ok():Reply {
        require(code in 200..299) { "服务请求失败（$code）" }
        return this
    }
}
class Http(private val client:OkHttpClient=OkHttpClient()) {
    private val direct=client.newBuilder().followRedirects(false).followSslRedirects(false)
        .callTimeout(45,TimeUnit.SECONDS).readTimeout(42,TimeUnit.SECONDS).build()
    fun send(url:String,headers:Map<String,String>,body:JSONObject?=null,method:String="POST"):Reply {
        val req=Request.Builder().url(url).apply {
            headers.forEach { (k,v)->header(k,v) }
            if(body!=null) method(method,body.toString().toRequestBody("application/json".toMediaType()))
        }.build()
        return direct.newCall(req).execute().use {
            val bytes=it.peekBody(48L*1024*1024+1).bytes()
            require(bytes.size<=48*1024*1024) { "服务返回文件过大" }
            Reply(it.code,String(bytes),it.headers)
        }
    }
}

val catalogFields=listOf("customAirports","customAirlines","airlineColors","airlineColors2")
fun JSONObject.obj(k:String)=optJSONObject(k) ?: JSONObject()
fun mergeBooks(local:Book,remote:Book,base:JSONObject):Book {
    val deleted=JSONObject()
    val cutoff=Instant.now().minus(180,ChronoUnit.DAYS).toString()
    for(b in listOf(remote,local)) {
        val d=b.json.obj("deleted")
        for(id in d.keys()) if(d.str(id)>=cutoff && d.str(id)>deleted.str(id)) deleted.put(id,d.str(id))
    }
    val byId=mutableMapOf<String,Flight>()
    for(f in remote.flights+local.flights)
        if(f["updatedAt"] >= (byId[f.id]?.get("updatedAt") ?: "")) byId[f.id]=f
    val rows=byId.values.filter { deleted.str(it.id)<=it["updatedAt"] }
        .sortedWith(compareBy({it.date},{it.num},{it.id})).map { it.raw }
    val ts=JSONObject()
    val result=JSONObject().put("flights",JSONArray(rows)).put("deleted",deleted).put("fieldTs",ts)
    for(k in catalogFields) {
        val l=local.json.obj("fieldTs").str(k)
        val r=remote.json.obj("fieldTs").str(k)
        ts.put(k,maxOf(l,r))
        val source=if(r>l || (r==l && local.json.obj(k).length()==0)) remote else local
        result.put(k,source.json.obj(k))
    }
    return Book(result,base)
}

fun equivalent(a:Any?,b:Any?):Boolean=when {
    a is JSONObject && b is JSONObject -> a.length()==b.length() && a.keys().asSequence().all { b.has(it) && equivalent(a.get(it),b.get(it)) }
    a is JSONArray && b is JSONArray -> a.length()==b.length() && (0 until a.length()).all { equivalent(a.get(it),b.get(it)) }
    else -> a==b
}

class GitHub(private val token:String,private val http:Http=Http()) {
    private fun call(path:String,body:JSONObject?=null,verb:String="PUT"):Reply {
        require(token.isNotBlank()) { "请填写 GitHub 访问令牌" }
        val r=http.send("https://api.github.com/$path",mapOf("Authorization" to "Bearer $token",
            "Accept" to "application/vnd.github+json","X-GitHub-Api-Version" to "2022-11-28"),body,verb)
        require(r.code!=401 && r.code!=403) { "请检查令牌和仓库读写权限" }
        return r
    }
    fun verify(repo:String):Boolean {
        require(repo.matches(Regex("[A-Za-z0-9-]+/[A-Za-z0-9_.-]+")) && repo.substringAfter('/') !in listOf(".","..")) { "请填写 用户名/仓库名" }
        val r=call("repos/$repo")
        if(r.code==404) return false
        require(r.ok().obj().get("private")==true) { "仅允许同步到私有仓库" }
        return true
    }
    fun connect(path:String,create:Boolean=false):Pair<String,Boolean> {
        val user=call("user").ok().obj().getString("login")
        val repo=path.trim().ifEmpty { "$user/flightlog-data" }
        if(verify(repo)) return repo to true
        if(!create) return repo to false
        require(repo.substringBefore('/').equals(user,true)) { "只能在本人账户下创建仓库" }
        call("user/repos",JSONObject().put("name",repo.substringAfter('/')).put("private",true),"POST").ok()
        return repo to verify(repo)
    }
    private fun get(repo:String,name:String):Pair<JSONObject,String>? {
        val response=call("repos/$repo/contents/$name")
        if(response.code==404) return null
        val file=response.ok().obj()
        val sha=file.getString("sha")
        require(sha.matches(Regex("[a-fA-F0-9]{40,64}")))
        val src=if(file.str("encoding")=="none") call("repos/$repo/git/blobs/$sha").ok().obj() else file
        return JSONObject(String(Base64.getMimeDecoder().decode(src.getString("content")))) to sha
    }
    fun sync(repo:String,local:Book,base:JSONObject,prefs:JSONObject):Pair<Book,JSONObject> {
        check(verify(repo)) { "仓库不可见，请检查权限" }
        repeat(3) {
            val data=get(repo,"flightlog.json")
            val settings=get(repo,"settings.json")
            val merged=if(data==null) local else mergeBooks(local,Book(data.first.copyJson(),base),base)
            val source=if((settings?.first?.str("updatedAt") ?: "")>prefs.str("updatedAt")) settings!!.first else prefs
            val values=JSONObject()
            if(source.obj("vals").has("panDir")) values.put("panDir",source.obj("vals").str("panDir"))
            val shared=JSONObject().put("vals",values).put("updatedAt",source.str("updatedAt").ifBlank { stamp() })
            fun put(name:String,obj:JSONObject,prev:Pair<JSONObject,String>?):Boolean {
                if(equivalent(prev?.first,obj)) return true
                val body=JSONObject().put("message","FlightLog sync "+stamp()).put("sha",prev?.second)
                    .put("content",Base64.getEncoder().encodeToString(obj.toString().toByteArray()))
                val r=call("repos/$repo/contents/$name",body)
                if(r.code in listOf(409,422)) return false
                r.ok()
                return true
            }
            if(put("flightlog.json",merged.json,data) && put("settings.json",shared,settings)) return merged to shared
        }
        error("仓库仍在更新，已保留本机记录")
    }
}
