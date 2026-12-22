package dev.magictiles.android

import androidx.compose.animation.*
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.*
import dev.magictiles.android.game.*
import dev.magictiles.android.settings.tr

@Composable internal fun LearningCenter(onBack:()->Unit,onReplay:()->Unit) {
    val context=LocalContext.current
    val p=remember(context){context.getSharedPreferences("interface",0)}
    val style=p.getString("style","Spectrum")
    val theme=p.getString("theme","Classic") ?: "Classic"
    val accent=remember(theme,context){RhythmSpectrum.accent(GameLooks.resolve(theme,GameLooks.all(context)).accent)}
    var seen by remember{mutableStateOf(p.getString(GuideProgress.storageKey,"").orEmpty())}
    var enabled by remember{mutableStateOf(p.getBoolean("tips",false))}
    GuideCenterContent(style!="Legacy",accent,introReducedMotion(),seen,enabled,{v->seen=v;p.edit().putString(GuideProgress.storageKey,v).apply()},
        {active->enabled=active;p.edit().putBoolean("tips",active).apply()},onBack,onReplay)
}

@Composable internal fun GuideCenterContent(spectrum:Boolean,accent:Color,reduced:Boolean,seen:String,enabled:Boolean,
    setSeen:(String)->Unit,setEnabled:(Boolean)->Unit,onBack:()->Unit,onReplay:()->Unit){
    // Disclosure groups are independent. Restoring one must not collapse another.
    var openGroups by rememberSaveable{mutableStateOf("")}
    val opened=remember(openGroups){GuideProgress.parse(openGroups)}
    val read=remember(seen){GuideProgress.parse(seen)}
    val title=tr("onboard.help")
    val back=tr("Back")
    val quiet=Color.White.copy(alpha=.62f)
    Column(Modifier.fillMaxSize().background(RhythmSpectrum.Base),horizontalAlignment=Alignment.CenterHorizontally){
        if(spectrum)Row(Modifier.fillMaxWidth().padding(horizontal=16.dp,vertical=8.dp),
            horizontalArrangement=Arrangement.spacedBy(12.dp),verticalAlignment=Alignment.CenterVertically){
            Box(Modifier.size(44.dp).testTag("guide.back").rhythmTap(label=back,onClick=onBack).background(RhythmSpectrum.Surface),
                contentAlignment=Alignment.Center){GuideChevron(accent,true,false,20.dp)}
            Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)){
                IntroText("MAGIC TILES / SPECTRUM",11,FontWeight.Bold,quiet,tracking=1.sp)
                IntroText(title.uppercase(),26,FontWeight.Black,italic=true,maxLines=2,modifier=Modifier.semantics{heading()})
            }
        }else Row(Modifier.fillMaxWidth().padding(horizontal=10.dp).heightIn(min=44.dp),verticalAlignment=Alignment.CenterVertically){
            Box(Modifier.size(44.dp).testTag("guide.back").rhythmTap(label=back,onClick=onBack),contentAlignment=Alignment.Center){GuideChevron(accent,true,false,20.dp)}
            Box(Modifier.weight(1f),contentAlignment=Alignment.Center){IntroText(title,17,FontWeight.SemiBold,modifier=Modifier.semantics{heading()})}
            Spacer(Modifier.size(44.dp))
        }
        Column(Modifier.widthIn(max=620.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement=Arrangement.spacedBy(12.dp)){
            IntroText(tr("onboard.help.detail"),15,color=quiet)
            IntroTips(enabled,accent,reduced,detail=false){setEnabled(!enabled)}
            GuideProgress.topics.forEach{(category,tips)->
                val isOpen=category in opened
                val count=tips.count{it in read}
                Column(Modifier.fillMaxWidth().background(RhythmSpectrum.Surface).padding(12.dp)){
                    Row(Modifier.fillMaxWidth().heightIn(min=44.dp).testTag("guide.group."+category)
                        .rhythmTap{openGroups=if(isOpen)GuideProgress.remove(listOf(category),openGroups) else GuideProgress.mark(category,openGroups)},
                        horizontalArrangement=Arrangement.spacedBy(8.dp),verticalAlignment=Alignment.CenterVertically){
                        IntroText(tr("onboard.module."+category),17,FontWeight.SemiBold,modifier=Modifier.weight(1f))
                        IntroText("$count/"+tips.size,12,FontWeight.Bold,accent,modifier=Modifier.testTag("guide.count."+category))
                        GuideChevron(accent,false,isOpen,13.dp)
                    }
                    AnimatedVisibility(isOpen,enter=if(reduced)EnterTransition.None else expandVertically()+fadeIn(),
                        exit=if(reduced)ExitTransition.None else shrinkVertically()+fadeOut()){
                        Column(Modifier.fillMaxWidth().padding(top=12.dp),verticalArrangement=Arrangement.spacedBy(12.dp)){
                            tips.forEach{id->
                                val got=tr("onboard.gotIt")
                                Column(verticalArrangement=Arrangement.spacedBy(4.dp)){
                                    Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){
                                        IntroText(tr("onboard.tip."+id),15,FontWeight.Bold,modifier=Modifier.weight(1f))
                                        val marked=id in read
                                        Box(Modifier.size(44.dp).testTag("guide.mark."+id).semantics{selected=marked}.rhythmTap(label=got){
                                            setSeen(GuideProgress.mark(id,seen))
                                        },contentAlignment=Alignment.Center){
                                            Canvas(Modifier.size(18.dp)){
                                                if(marked)drawCircle(accent) else drawCircle(accent,size.minDimension*.46f,style=Stroke(1.3.dp.toPx()))
                                            }
                                            if(marked)IntroIcon(IntroGlyph.Check,RhythmSpectrum.ink(accent),12.dp)
                                        }
                                    }
                                    IntroText(tr("onboard.tip."+id+".detail"),12,color=quiet)
                                }
                            }
                            Box(Modifier.heightIn(min=44.dp).testTag("guide.replay."+category).rhythmTap{
                                setSeen(GuideProgress.remove(tips,seen));setEnabled(true)
                            },contentAlignment=Alignment.CenterStart){IntroText(tr("onboard.replayTips"),15,FontWeight.Bold,accent)}
                        }
                    }
                }
            }
            Box(Modifier.fillMaxWidth().heightIn(min=52.dp).testTag("guide.replaySetup").rhythmTap(onClick=onReplay)
                .background(accent,RhythmSlant(0f,.20f)),contentAlignment=Alignment.Center){
                IntroText(tr("onboard.replay"),17,FontWeight.SemiBold,RhythmSpectrum.ink(accent),italic=true)
            }
        }
    }
}

@Composable private fun GuideChevron(color:Color,back:Boolean,down:Boolean,extent:Dp){
    Canvas(Modifier.size(extent)){
        val s=size.minDimension
        fun p(x:Float,y:Float)=Offset(s*x,s*y)
        val a:Offset;val b:Offset;val c:Offset
        when{
            back->{a=p(.67f,.13f);b=p(.31f,.50f);c=p(.67f,.87f)}
            down->{a=p(.14f,.34f);b=p(.50f,.69f);c=p(.86f,.34f)}
            else->{a=p(.34f,.14f);b=p(.69f,.50f);c=p(.34f,.86f)}
        }
        drawPath(Path().apply{moveTo(a.x,a.y);lineTo(b.x,b.y);lineTo(c.x,c.y)},color,style=Stroke(s*.12f,cap=StrokeCap.Round,join=StrokeJoin.Round))
    }
}
