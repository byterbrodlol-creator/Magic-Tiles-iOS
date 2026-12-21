package dev.magictiles.android.sources.online

internal object CatalogPaging {
    fun <T> merge(previous:List<T>, incoming:SearchPage<T>,requested:Int,key:(T)->String):SearchPage<T> {
        val rows=(previous+incoming.items).distinctBy(key)
        // Restricted rows can yield an empty public page. Follow its next cursor, but stop if the
        // provider ignored offset and returned an entirely repeated non-empty page instead.
        val end=incoming.items.isNotEmpty()&&requested>1&&rows.size==previous.size
        return SearchPage(rows,incoming.next?.takeIf{it>requested&&!end})
    }
}
