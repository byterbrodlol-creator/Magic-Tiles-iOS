package dev.magictiles.android.settings
import android.content.Context
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalConfiguration
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap

object MagicStrings {
    private val cache=ConcurrentHashMap<String,Map<String,String>>()
    fun translate(context:Context,key:String,language:String=context.resources.configuration.locales[0].language):String {
        val lang=if(language=="ru") "ru" else "en"
        val map=cache.getOrPut(lang){context.assets.open("localization/$lang.json").bufferedReader().use{r->val o=JSONObject(r.readText());o.keys().asSequence().associateWith{o.getString(it)}}}
        return map[key]?:key
    }
}
@Composable fun tr(key:String):String=MagicStrings.translate(LocalContext.current,key,LocalConfiguration.current.locales[0].language)

