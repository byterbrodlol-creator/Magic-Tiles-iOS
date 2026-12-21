package dev.magictiles.android.library

import dev.magictiles.android.sources.online.CatalogRules
import dev.magictiles.android.sources.online.PublicCatalog
import java.net.URI

internal data class ArchiveLibraryLinks(val source:String,val license:String)

/** Restore can hold offline historical attribution. Only open verified official URLs from a user tap. */
internal fun archiveLibraryLinks(source:String?,license:String?):ArchiveLibraryLinks?{
    if(source.isNullOrBlank()||source.length>2048||license.isNullOrBlank()||license.length>2048)return null
    val details=runCatching{URI(source)}.getOrNull()?:return null
    if(details.scheme!="https"&&details.scheme!="http")return null
    if(details.host?.lowercase(java.util.Locale.ROOT) !in setOf("archive.org","www.archive.org")||
        details.rawUserInfo!=null||details.port!=-1||details.rawQuery!=null||details.rawFragment!=null)return null
    val endpoint=details.rawPath.removeSuffix("/")
    if(!endpoint.startsWith("/details/"))return null
    val id=endpoint.removePrefix("/details/")
    if(!CatalogRules.id(PublicCatalog.ARCHIVE,id))return null
    val checked=CatalogRules.archiveLicense(license).license?.toString()?:return null
    return ArchiveLibraryLinks("https://archive.org/details/$id",checked)
}
