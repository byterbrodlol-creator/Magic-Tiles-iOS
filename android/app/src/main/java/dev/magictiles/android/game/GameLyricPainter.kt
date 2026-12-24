package dev.magictiles.android.game

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Typeface
import org.json.JSONObject
import java.text.Normalizer
import java.util.Locale
import kotlin.math.*

private fun norm(s:String)=Normalizer.normalize(s,Normalizer.Form.NFC).lowercase(Locale.ROOT).replace('ё','е')
    .replace('’','\'').replace('‘','\'').replace('–','-').trim{!it.isLetterOrDigit()}
private data class Lexeme(val lemma:String,val weight:Int)
private data class Phrase(val words:List<String>,val accents:Set<String>)
private class Lexicon(ctx:Context){
    val entries=mutableMapOf<String,Lexeme>();val phrases=mutableMapOf<String,MutableList<Phrase>>()
    init{
        val doc=JSONObject(ctx.assets.open("semantic-lexicon.json").bufferedReader().use{it.readText()})
        val es=doc.getJSONArray("entries")
        for(i in 0 until es.length()){
            val e=es.getJSONObject(i);val value=Lexeme(norm(e.getString("lemma")),e.getInt("weight"));val forms=e.getJSONArray("forms")
            for(j in -1 until forms.length()){
                val f=if(j<0)value.lemma else norm(forms.getString(j));val old=entries[f]
                if(f.isNotBlank()&&(old==null||old.weight<value.weight||old.weight==value.weight&&value.lemma==f))entries[f]=value
            }
        }
        val ps=doc.getJSONArray("phrases")
        for(i in 0 until ps.length()){
            val p=ps.getJSONObject(i);val w=p.getJSONArray("words");val a=p.getJSONArray("accents")
            val words=(0 until w.length()).map{val k=norm(w.getString(it));entries[k]?.lemma ?: k}
            if(words.isNotEmpty())phrases.getOrPut(words.first()){ArrayList()}.add(Phrase(words,(0 until a.length()).map{val k=norm(a.getString(it));entries[k]?.lemma ?: k}.toSet()))
        }
        phrases.values.forEach{v->v.sortByDescending{it.words.size}}
    }
    companion object{@Volatile private var shared:Lexicon?=null
        fun get(ctx:Context):Lexicon=shared?:synchronized(this){shared ?: Lexicon(ctx.applicationContext).also{shared=it}}}
}
private val literals=mapOf("red" to 0xffef454a.toInt(),"красный" to 0xffef454a.toInt(),"blue" to 0xff4b8ff6.toInt(),"синий" to 0xff4b8ff6.toInt(),
    "green" to 0xff45bf76.toInt(),"зеленый" to 0xff45bf76.toInt(),"yellow" to 0xffffce4d.toInt(),"желтый" to 0xffffce4d.toInt(),
    "purple" to 0xffad6aff.toInt(),"фиолетовый" to 0xffad6aff.toInt(),"pink" to 0xffec6caa.toInt(),"розовый" to 0xffec6caa.toInt(),
    "black" to 0xff343247.toInt(),"черный" to 0xff343247.toInt(),"white" to 0xffefefee.toInt(),"белый" to 0xffefefee.toInt(),
    "gold" to 0xffffc95b.toInt(),"золотой" to 0xffffc95b.toInt(),"orange" to 0xffed9245.toInt(),"оранжевый" to 0xffed9245.toInt())
private fun inkMix(a:Int,b:Int,x:Float)=Color.rgb((Color.red(a)*(1-x)+Color.red(b)*x).roundToInt(),(Color.green(a)*(1-x)+Color.green(b)*x).roundToInt(),(Color.blue(a)*(1-x)+Color.blue(b)*x).roundToInt())
private data class Candidate(val line:Int,val word:Int,val pos:Int,val score:Double,val group:Int)
private data class Painted(val text:String,val caps:String,val lemma:String,var marked:Boolean=false,var offset:Long=0)
private val rainbows=setOf("rainbow","радуга")
private val negations=setOf("never","no","not","но","не","ни","but")
private fun styles(ctx:Context,s:GameLyricScore,semantic:Boolean,literal:Boolean):List<List<Painted>>{
    val lex=if(semantic||literal)Lexicon.get(ctx)else null
    val rows=s.words.mapIndexed{i,words->words.map{range->val txt=s.lines[i].text.substring(range)
        val k=norm(txt);Painted(txt,txt.uppercase(Locale.ROOT),lex?.entries?.get(k)?.lemma ?: k)}}
    if(lex==null)return rows
    val eligible=mutableListOf<Candidate>();val last=mutableMapOf<String,Int>();var pos=0;var serial=0
    for((i,row)in rows.withIndex()){
        val groups=IntArray(row.size){-1}
        if(semantic) for(j in row.indices){
            val p=lex.phrases[row[j].lemma]?.firstOrNull{p->j+p.words.size<=row.size && p.words.indices.all{k->row[j+k].lemma==p.words[k]}} ?: continue
            serial++;for(k in p.words.indices)if(row[j+k].lemma in p.accents)groups[j+k]=serial
        }
        for((j,w)in row.withIndex()){
            val word=norm(w.text);val weight=max(if(semantic)lex.entries[word]?.weight ?: 0 else 0,if(literal && (w.lemma in literals || w.lemma in rainbows))8 else 0)
            val repeat=last.put(w.lemma,pos)?.let{pos-it<12} ?: false
            val group=groups[j];val contrast=if(j>0 && row[j-1].lemma in negations)1 else 0
            val rank=(if(group>=0)max(weight,6)+2 else weight)+contrast+(if(j==row.lastIndex).5 else 0.0)-(if(repeat && group<0)4 else if(repeat)2 else 0)
            if(rank>=6 && (group>=0||weight>=6))eligible+=Candidate(i,j,pos,rank,group)
            pos++
        }
    }
    val budget=min(if(pos<=4)1 else floor(pos*.30).toInt(),max(if(pos>0)1 else 0,(pos*.22).roundToInt()))
    val selected=mutableMapOf<Int,Int>();val perLine=IntArray(rows.size)
    for(c in eligible.sortedWith(compareByDescending<Candidate>{it.score}.thenBy{it.pos})){
        if(selected.size>=budget)break
        val len=rows[c.line].size;val maxLine=if(len<=4)1 else if(len<=9)2 else max(2,(len*.25).toInt())
        if(perLine[c.line]>=maxLine)continue
        if(listOf(c.pos-1,c.pos+1).any{n->n in selected && (c.group<0||selected[n]!=c.group)})continue
        if(((c.pos-11)..c.pos).any{start->(start until start+12).count(selected::contains)>=3})continue
        if(((c.pos-2)..c.pos).any{start->(start until start+3).all{it==c.pos||it in selected}})continue
        selected[c.pos]=c.group;perLine[c.line]++;rows[c.line][c.word].marked=true
    }
    return rows
}

/** Uses exactly the existing renderer's English/Russian semantic plan, not an estimate or a provider lookup. */
internal fun semanticLyricNoticeCount(context:Context,score:GameLyricScore)=
    styles(context,score,semantic=true,literal=false).sumOf{row->row.count{it.marked}}

/** One native canvas. Word geometry is stable throughout a line; only transforms and ink vary. */
internal class GameLyricPainter(context:Context,private val score:GameLyricScore,semantic:Boolean,private val literal:Boolean){
    private val rows=styles(context,score,semantic,literal)
    private val letterLimit=context.getSharedPreferences("rhythm-game",Context.MODE_PRIVATE)
        .getInt(RhythmLyricSettingsModel.letterKey,2).coerceIn(0,2)
    private val letterCuts=rows.map{row->
        val candidates=RhythmLyricSettingsModel.letterIndices(row.map{it.text},letterLimit)
        row.mapIndexed{i,token->
            if(i !in candidates)null
            else {
                val iterator=java.text.BreakIterator.getCharacterInstance(Locale.ROOT).apply{setText(token.caps)}
                val stops=mutableListOf(iterator.first());var edge=iterator.next()
                while(edge!=java.text.BreakIterator.DONE){stops.add(edge);edge=iterator.next()}
                stops.toIntArray()
            }
        }
    }
    private val autoKinetic=RhythmLyricSettingsModel.automaticKinetic(rows.size,score.lines.hashCode())
    private val paint=Paint(Paint.ANTI_ALIAS_FLAG or Paint.SUBPIXEL_TEXT_FLAG)
    private val condensed=Typeface.create("sans-serif-condensed",Typeface.BOLD)
    private val normal=Typeface.create("sans-serif-medium",Typeface.NORMAL)
    private val wave=Path()
    private var sizePrev= -1f
    private val widthCache=android.util.LruCache<String,Float>(800)
    private fun measure(t:String):Float=widthCache.get(t) ?: paint.measureText(t).also{widthCache.put(t,it)}
    private fun font(px:Float,heavy:Boolean){
        val id=if(heavy)-px else px
        if(id!=sizePrev){widthCache.evictAll();sizePrev=id}
        paint.typeface=if(heavy)condensed else normal;paint.textSize=px
    }
    private fun color(w:Painted,t:Double,ink:Int,accent:Int):Int{
        if(!w.marked)return ink
        if(literal && w.lemma in rainbows)return Color.HSVToColor(floatArrayOf(((t*14+225)%360).toFloat(),.63f,.91f))
        val literalColor=if(literal)literals[w.lemma]else null
        return if(literalColor!=null)inkMix(accent,literalColor,.82f)else inkMix(ink,accent,.65f)
    }
    private fun useColor(col:Int,opacity:Double){paint.color=col;paint.alpha=(opacity.coerceIn(0.0,1.0)*255).roundToInt()}
    private fun drawSpringLetters(c:Canvas,text:String,edges:IntArray,x:Float,baseline:Float,
                                  base:Float,progress:Double){
        val count=edges.size-1
        if(progress>=1){c.drawText(text,x,baseline,paint);return}
        var completed=0
        val top=baseline-base*1.45f
        val bottom=baseline+base*.33f
        for(i in 0 until count){
            val local=RhythmLyricSettingsModel.letterPhase(progress,i,count)
            if(local>=1){completed+=1;continue}
            if(local<=0)continue
            val left=x+measure(text.substring(0,edges[i]))
            val right=x+measure(text.substring(0,edges[i+1]))
            val center=(left+right)*.5f
            val motion=RhythmLyricSettingsModel.letterMotion(local).toFloat();val rest=1-motion
            c.save()
            c.translate(-base*(13f/43f)*rest,base*(20f/43f)*rest)
            c.rotate(-25*rest,center,baseline-base*.35f)
            c.scale(.30f+.70f*motion,.30f+.70f*motion,center,baseline-base*.35f)
            c.clipRect(left-(if(i==0)3f else 0f),top,right+(if(i==count-1)3f else 0f),bottom)
            c.drawText(text,x,baseline,paint)
            c.restore()
        }
        if(completed>0){
            c.save();c.clipRect(x-3f,top,x+measure(text.substring(0,edges[completed]))+if(completed==count)3f else 0f,bottom)
            c.drawText(text,x,baseline,paint);c.restore()
        }
    }

    fun draw(c:Canvas,w:Float,h:Float,dp:Float,t:Double,rate:Double,style:String,opacity:Float,incremental:Boolean,reduced:Boolean,ink:Int,accent:Int,kinetic:String,cinematic:String){
        val now=(t*1000).toLong();val index=score.active(now);if(index<0)return
        val start=score.lines[index].at ?: return;val end=score.ends[index];val y=h*.43f
        val visible=if(reduced||score.connected(index,index+1))1.0 else GameFxTimeline.smooth((end-now)/min(350*rate,(end-start)*.5).coerceAtLeast(1.0))
        c.save();c.clipRect(0f,max(0f,y-h*.18f),w,min(h,y+h*.18f))
        if(style=="Wave"||style=="Slide Up"){
            val progress=if(reduced)1.0 else ((now-start)/(min(540*rate,(end-start).toDouble())).coerceAtLeast(1.0)).coerceIn(0.0,1.0)
            val px=min(24f*dp,w*.055f);font(if(style=="Wave")17f*dp else px,false)
            val spacing=paint.textSize*1.72f
            for(rel in -2..1){
                val i=index+rel;if(i !in rows.indices||rows[i].isEmpty())continue
                if(rel==-2 && (!score.connected(index-2,index-1)||!score.connected(index-1,index)))continue
                if(rel==-1 && !score.connected(i,index) || rel==1&&!score.connected(index,i))continue
                val delay=(rel+2)*.08;val progressRow=GameFxTimeline.smooth((progress-delay)/(1-delay))
                fun emphasis(n:Int)=if(n==0)1.0 else if(abs(n)==1).32 else 0.0
                val previous=if(score.connected(index-1,index))emphasis(rel+1)else 0.0
                val alpha=opacity*(previous+(emphasis(rel)-previous)*progressRow)*visible
                if(alpha<=.001)continue
                val baseline=y+(rel+1-progressRow).toFloat()*spacing
                val words=rows[i];val space=measure(" ");val span=words.sumOf{(measure(it.text)+space).toDouble()}.toFloat()
                if(span<=0)continue
                if(style=="Slide Up"){
                    c.save();val fit=min(1f,w*.92f/span);c.scale(fit,fit,w/2,baseline)
                    var x=(w-span)/2
                    for(word in words){useColor(color(word,t,ink,accent),alpha*(if(word.marked)1.5 else 1.0));c.drawText(word.text,x,baseline,paint);x+=measure(word.text)+space}
                    c.restore()
                }else{
                    val cycle=span+measure("·   ");val shift=if(reduced)0f else (t*32*dp%cycle).toFloat()
                    // Text-on-path preserves shaping for connected scripts and combining marks.
                    wave.reset();val left= -w*.3f;wave.moveTo(left,baseline)
                    var x=left;val step=max(6f,8f*dp)
                    while(x<=w*1.4){val offset=if(reduced)0f else sin(x/(60*dp)+t*1.5+i)*4.0*dp
                        wave.lineTo(x,baseline+offset.toFloat());x+=step}
                    var base= -shift
                    while(base<w){var at=base
                        for(word in words){if(at+measure(word.text)>0 && at<w){useColor(color(word,t,ink,accent),alpha*(if(word.marked)1.45 else 1.0));c.drawTextOnPath(word.text,wave,at-left,0f,paint)}
                            at+=measure(word.text)+space}
                        useColor(ink,alpha);c.drawTextOnPath("·",wave,at-left,0f,paint);base+=cycle
                    }
                }
            }
        }else{
            val row=rows[index];if(row.isEmpty()){c.restore();return}
            val base=min(36f*dp,w*.089f);font(base,true)
            val gap=base*.22f;val limit=w*.92f
            val lines=ArrayList<MutableList<Int>>();var current=ArrayList<Int>();var lineWidth=0f
            for((i,tok)in row.withIndex()){
                val size=measure(tok.caps);if(current.isNotEmpty()&&lineWidth+size>limit){lines+=current;current=ArrayList();lineWidth=0f}
                current+=i;lineWidth+=size+gap
            };if(current.isNotEmpty())lines+=current
            val step=base*1.05f;val available=h*.30f;val scale=min(1f,min(available/(step*lines.size).coerceAtLeast(1f),limit/(row.maxOf{measure(it.caps)}).coerceAtLeast(1f)))
            c.save();c.scale(scale,scale,w/2,y)
            val kineticChoice=RhythmLyricSettingsModel.transition(kinetic)
            val chosen=if(style=="Kinetic"){if(kineticChoice=="Auto")autoKinetic[index]else kineticChoice}
                else if(cinematic=="Auto")listOf("Chromatic Burst","Morph Focus","3D Camera")[index%3]else cinematic
            val onsets=DoubleArray(row.size){i->
                val exact=score.lines[index].cues.lastOrNull{it.start<=score.words[index][i].first}
                if(!incremental)start+i*min(60.0,(end-start)*.42/row.size) else exact?.at?.toDouble() ?: (start+(end-start)*i.toDouble()/row.size)
            }
            for((lineNo,line) in lines.withIndex()){
                val bw=line.sumOf{measure(row[it].caps).toDouble()}.toFloat()+gap*(line.size-1)
                var x=(w-bw)/2;val by=y+(lineNo-(lines.size-1)*.5f)*step+base*.32f
                for(i in line){
                    val token=row[i];val text=token.caps;val width=measure(text)
                    val onset=onsets[i]
                    var next=end.toDouble()
                    for(j in i+1 until onsets.size)if(onsets[j]>onset+.0001){next=min(next,onsets[j]);break}
                    val budget=RhythmLyricSettingsModel.cueBudget(onset,next,rate)
                    var edges=if(!reduced && chosen=="Spring Type-In")letterCuts[index][i]else null
                    val springTime=edges?.let{RhythmLyricSettingsModel.springDuration(it.size-1,budget,rate)} ?: 0.0
                    if(springTime<=0.0)edges=null
                    val transition=if(chosen=="Spring Type-In" && edges==null)"Split Reveal" else chosen
                    val dur=if(edges!=null)springTime else if(chosen=="Spring Type-In")min(budget,180*rate)
                        else min(310.0*rate,max(50.0,(end-start).toDouble()/row.size*.9))
                    val phase=if(now<onset)0.0 else if(reduced||dur<=0.0)1.0 else ((now-onset)/dur).coerceIn(0.0,1.0)
                    if(phase>0.0){
                        c.save();val easing=GameFxTimeline.smooth(phase);val rest=(1-easing).toFloat()
                        val opacityNow=opacity*visible*(if(token.marked)1.8 else 1.0)*(if(edges!=null)1.0 else easing)
                        if(edges!=null){
                            useColor(color(token,t,ink,accent),opacityNow)
                            drawSpringLetters(c,text,edges,x,by,base,phase)
                            c.restore();x+=width+gap;continue
                        }
                        when(transition){
                            "Cube Horizontal"->{c.skew(rest*.55f,0f);c.scale((.1f+.9f*easing).toFloat(),1f,x+width/2,by)}
                            "Cube Vertical"->{c.skew(0f,rest*.08f);c.scale(1f,(.1+.9*easing).toFloat(),x+width/2,by)}
                            "Chromatic Burst"->{useColor(Color.CYAN,opacityNow*rest);c.drawText(text,x+rest*4*dp,by,paint);useColor(Color.MAGENTA,opacityNow*rest);c.drawText(text,x-rest*4*dp,by,paint)}
                            "Morph Focus"->{c.scale(1+.25f*rest,1+.25f*rest,x+width/2,by);if(rest>.02f)paint.setShadowLayer(rest*5*dp,0f,0f,accent)}
                            "3D Camera"->{c.scale(1+rest*.5f,1+rest*.5f,w*.5f,y);c.rotate(-rest*8,x+width/2,by)}
                            else->{c.translate(0f,rest*base*.23f);c.clipRect(x-2f,by-base*(.05f+easing.toFloat()),x+width+2,by+base*.4f)}
                        }
                        useColor(color(token,t,ink,accent),opacityNow);c.drawText(text,x,by,paint);paint.clearShadowLayer();c.restore()
                    };x+=width+gap
                }
            };c.restore()
        }
        c.restore()
    }
}
