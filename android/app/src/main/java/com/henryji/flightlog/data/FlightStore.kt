package com.henryji.flightlog.data

import android.app.Application
import android.content.Context
import android.net.Uri
import android.util.AtomicFile
import androidx.datastore.preferences.core.*
import androidx.datastore.preferences.preferencesDataStore
import androidx.lifecycle.*
import com.henryji.flightlog.core.*
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import org.json.*
import java.io.File

private val Context.settings by preferencesDataStore("appearance")
private val opaque = booleanPreferencesKey("opaque")

private class Repository(private val app: Application) {
    val base by lazy { JSONObject(app.assets.open("Catalog.json").bufferedReader().use { it.readText() }) }
    private val disk = AtomicFile(File(app.filesDir,"flightlog.json"))
    private val backups = File(app.filesDir,"backups")
    private fun hasBook() = disk.baseFile.exists() || File(disk.baseFile.path+".bak").exists()
    fun load() = Book(if (hasBook()) JSONObject(String(disk.readFully())) else JSONObject("""{"flights":[]}"""),base)
    fun history() = backups.listFiles().orEmpty().filter { it.extension=="json" }.sortedByDescending { it.name }
    fun commit(next: JSONObject): Book {
        val book=Book(next,base)
        if (hasBook()) {
            backups.mkdirs()
            File(backups,stamp()+".json").writeBytes(disk.readFully())
        }
        val out=disk.startWrite()
        try {
            out.write(next.toString().toByteArray())
            disk.finishWrite(out)
        } catch (e: Exception) { disk.failWrite(out); throw e }
        history().drop(40).forEach { it.delete() }
        return book
    }

    fun replacement(old: Book, text: String, allowEmpty:Boolean=false): JSONObject {
        val obj = if (text.trimStart().startsWith("[")) JSONObject().put("flights",JSONArray(text)) else JSONObject(text)
        val time=stamp()
        val next=JSONObject().put("flights",obj.getJSONArray("flights"))
        val changed=JSONObject()
        for (key in listOf("customAirports","customAirlines","airlineColors","airlineColors2")) {
            next.put(key,if (obj.has(key)) obj.getJSONObject(key) else old.json.optJSONObject(key) ?: JSONObject())
            val prior=old.json.obj("fieldTs").str(key)
            changed.put(key,if(equivalent(next.getJSONObject(key),old.json.obj(key))) prior else time)
        }
        next.put("fieldTs",changed)
        val imported=Book(next,base)
        require(allowEmpty || imported.flights.isNotEmpty()) { "文件中没有航段" }
        val deleted=old.json.optJSONObject("deleted")?.copyJson() ?: JSONObject()
        obj.optJSONObject("deleted")?.let { d ->
            for (id in d.keys()) deleted.put(id,maxOf(d.str(id),deleted.str(id)))
        }
        old.flights.forEach { deleted.put(it.id,time) }
        imported.flights.forEach { it.raw.put("updatedAt",time); deleted.remove(it.id) }
        return next.put("deleted",deleted)
    }
}

class FlightStore(private val app: Application): AndroidViewModel(app) {
    private val repo=Repository(app)
    private val state=MutableStateFlow<Book?>(null)
    val book=state.asStateFlow()
    val busy=MutableStateFlow(false)
    val error=MutableStateFlow<String?>(null)
    val backups=MutableStateFlow<List<File>>(emptyList())
    val solid=app.settings.data.map { it[opaque] ?: false }.stateIn(viewModelScope,SharingStarted.Eagerly,false)
    fun toggle() { viewModelScope.launch { app.settings.edit { it[opaque]=!solid.value } } }

    val services=app.getSharedPreferences("local",Context.MODE_PRIVATE)
    val vault=Vault(app)
    val lookup=Lookup(Http(),services)
    val syncStatus=MutableStateFlow(services.getString("status",null).orEmpty())
    val connected=MutableStateFlow(services.getString("repo",null).orEmpty())
    val english=MutableStateFlow(services.getBoolean("english",false))
    fun language(value:Boolean) {
        english.value=value
        services.edit().putBoolean("english",value).apply()
    }
    val appearance=MutableStateFlow(services.getString("appearance","跟随系统")!!)
    fun theme(value:String) {
        appearance.value=value
        services.edit().putString("appearance",value).apply()
    }
    private var scheduled:Job?=null
    private var syncing=false
    private var foreground=false
    fun active(value:Boolean) {
        foreground=value
        if(value) schedule(800) else scheduled?.cancel()
    }
    private fun schedule(wait:Long=2500) {
        scheduled?.cancel()
        if(foreground && connected.value.isNotBlank()) scheduled=viewModelScope.launch {
            delay(wait)
            sync()
        }
    }
    fun disconnect() {
        if(syncing) { error.value="同步进行中，请稍后断开"; return }
        scheduled?.cancel()
        services.edit().remove("repo").remove("status").remove("shared").apply()
        connected.value=""
        syncStatus.value=""
        runIO { vault.save("token" to ""); null }
    }
    fun connect(repo:String,token:String) {
        if(syncing) { error.value="正在同步，请稍后重试"; return }
        runIO({
            connected.value=repo
            schedule(300)
        }) {
            vault.save("token" to token)
            services.edit().putString("repo",repo).remove("shared").apply()
            null
        }
    }
    fun sync() {
        val path=connected.value
        val snapshot=state.value ?: return
        if(path.isEmpty() || syncing) return
        if(busy.value) { schedule(); return }
        syncing=true
        syncStatus.value="正在合并航班…"
        viewModelScope.launch {
            try {
                val (merged,shared)=withContext(Dispatchers.IO) {
                    GitHub(vault.read("token")).sync(path,snapshot,repo.base,JSONObject(services.getString("shared","{}")!!))
                }
                if(state.value!==snapshot || busy.value) {
                    syncStatus.value="本机已有新更改，即将再次同步"
                    schedule()
                } else {
                    if(!equivalent(snapshot.json,merged.json)) {
                        busy.value=true
                        try {
                            state.value=withContext(Dispatchers.IO) { repo.commit(merged.json) }
                            backups.value=withContext(Dispatchers.IO) { repo.history() }
                        } finally { busy.value=false }
                    }
                    syncStatus.value="上次同步 "+java.time.LocalDateTime.now().withNano(0).toString().replace("T"," ")
                    services.edit().putString("shared",shared.toString()).putString("status",syncStatus.value).apply()
                }
            } catch(e:Exception) {
                syncStatus.value="同步失败 · "+e.message
                schedule(60000)
            } finally { syncing=false }
        }
    }
    fun excel(uri:Uri)=runIO {
        requireNotNull(app.contentResolver.openOutputStream(uri,"wt")).use { Excel.write(state.value!!.flights,it) }
        null
    }
    fun catalog(airport:Boolean,code:String,value:JSONObject?,done:()->Unit)=runIO(done) {
        val book=state.value!!
        val next=book.json.copyJson()
        val time=stamp()
        val ts=next.obj("fieldTs")
        fun update(field:String,item:Any?) {
            val dict=next.obj(field)
            if(item==null) dict.remove(code) else dict.put(code,item)
            next.put(field,dict)
            ts.put(field,time)
        }
        require(code.matches(Regex(if(airport) "[A-Z0-9]{2,4}" else "[A-Z0-9]{2}"))) { "请检查代码" }
        if(value!=null) {
            require(value.str("name").isNotBlank()) { "请填写名称" }
            value.put("custom",true)
        }
        if(airport) {
            if(value==null && !repo.base.obj("airports").has(code))
                require(book.flights.none { it.dep==code || it.arr==code }) { "该机场仍有航班使用" }
            update("customAirports",value)
        } else {
            if(value!=null) {
                require(value.str("color").matches(Regex("#[0-9a-fA-F]{6}"))) { "主色应为 #RRGGBB" }
                require(value.str("color2").isEmpty() || value.str("color2").matches(Regex("#[0-9a-fA-F]{6}"))) { "副色应为 #RRGGBB" }
            }
            update("customAirlines",value)
            update("airlineColors",value?.str("color"))
            update("airlineColors2",value?.str("color2")?.ifBlank { null })
        }
        next.put("fieldTs",ts)
        if(airport) {
            val updated=Book(next,repo.base)
            val rows=JSONArray()
            for(f in updated.flights) {
                if((f.dep==code || f.arr==code) && f["depTime"].isNotEmpty() && f["arrTime"].isNotEmpty()
                    && f.dep in updated.airports && f.arr in updated.airports) {
                    rows.put(updated.calculate(f.raw.copyJson()))
                } else rows.put(f.raw)
            }
            next.put("flights",rows)
        }
        repo.commit(next)
    }
    fun clearAll()=runIO {
        val current=state.value!!
        val deleted=current.json.obj("deleted").copyJson()
        val ts=JSONObject()
        val time=stamp()
        current.flights.forEach { deleted.put(it.id,time) }
        catalogFields.forEach { ts.put(it,time) }
        repo.commit(JSONObject().put("flights",JSONArray()).put("deleted",deleted).put("fieldTs",ts))
    }
    private fun runIO(done: ()->Unit={}, work: ()->Book?) {
        if (busy.value) { error.value="正在写入，请稍后重试"; return }
        busy.value=true
        viewModelScope.launch {
            try {
                val result=withContext(Dispatchers.IO) { work() }
                if (result!=null) { state.value=result; schedule() }
                done()
            } catch (e: Exception) {
                error.value=e.localizedMessage ?: "无法处理文件，请检查格式"
            } finally {
                backups.value=withContext(Dispatchers.IO) { repo.history() }
                busy.value=false
            }
        }
    }
    init { runIO { repo.load() } }
    fun save(row: JSONObject,done: ()->Unit) = runIO(done) {
        val current=state.value!!
        val id=row.str("id")
        if(id.isNotEmpty()) require(current.flights.find { it.id==id }?.get("updatedAt")==row.str("updatedAt")) {
            "此航段已在其他设备更新，请重新打开编辑"
        }
        repo.commit(current.saveFlight(row))
    }
    fun undo(f:Flight)=runIO {
        val row=f.raw.copyJson().put("updatedAt",stamp())
        repo.commit(state.value!!.change(f.id,row))
    }
    fun delete(id: String,done: ()->Unit) = runIO(done) { repo.commit(state.value!!.change(id)) }
    fun restore(file: File) = runIO {
        if (state.value == null) repo.commit(JSONObject(file.readText()))
        else repo.commit(repo.replacement(state.value!!,file.readText(),true))
    }
    data class Preview(val original:Book,val source:String,val count:Int,val backup:Boolean)
    fun preview(uri:Uri?,file:File?):Preview {
        val current=state.value!!
        val text=if(file!=null) file.readText() else readImport(requireNotNull(uri))
        return Preview(current,text,repo.replacement(current,text,file!=null).getJSONArray("flights").length(),file!=null)
    }
    fun applyPreview(value:Preview,done:()->Unit)=runIO(done) {
        require(value.original===state.value) { "本机记录已更新，请重新选择备份" }
        repo.commit(repo.replacement(value.original,value.source,value.backup))
    }
    private fun readImport(uri:Uri):String {
        val bytes=requireNotNull(app.contentResolver.openInputStream(uri)).use { stream ->
            val out=java.io.ByteArrayOutputStream()
            val buffer=ByteArray(8192)
            while (true) {
                val n=stream.read(buffer)
                if (n<0) break
                require(out.size()+n<=32*1024*1024) { "文件超过 32 MB" }
                out.write(buffer,0,n)
            }
            out.toByteArray()
        }
        return String(bytes)
    }
    fun export(uri: Uri) = runIO {
        val json=state.value!!.json.copyJson().put("app","FlightLog").put("version",1).put("exportedAt",stamp())
        requireNotNull(app.contentResolver.openOutputStream(uri,"wt")).use { it.write(json.toString(2).toByteArray()) }
        null
    }
}
