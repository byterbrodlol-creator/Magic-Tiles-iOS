package dev.magictiles.android.game

import android.content.Context
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.animation.*
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import coil.Coil
import coil.request.CachePolicy
import coil.request.ImageRequest
import dev.magictiles.android.library.Art
import dev.magictiles.android.model.Track
import dev.magictiles.android.settings.tr
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlin.math.*

private val studioQuiet=Color.White.copy(alpha=.65f)

@Composable internal fun GameLookDialog(context:Context,selected:String,set:(String)->Unit,close:()->Unit,
    spectrum:Boolean=true,tracks:List<Track> = emptyList(),adaptive:GamePalette?=null,profile:GamePalette?=null,
    changed:(List<SavedGameLook>)->Unit={}){
    var extractionBack by remember{mutableStateOf<(() -> Unit)?>(null)}
    Dialog(onDismissRequest={extractionBack?.invoke() ?: close()},properties=DialogProperties(usePlatformDefaultWidth=false,decorFitsSystemWindows=false)){
        GameThemeStudio(context,selected,tracks,spectrum,set,close,adaptive,profile,changed,Modifier.systemBarsPadding(),
            onHostBack={extractionBack=it})
    }
}

/** Native/GameThemeEditor.swift:7–158. No network callbacks; artwork choices only use
 * local library covers provided by the owning RHYTHM screen. */
@Composable internal fun GameThemeStudio(
    context:Context,selected:String,tracks:List<Track>,spectrum:Boolean,choose:(String)->Unit,close:()->Unit,
    adaptive:GamePalette?=null,profile:GamePalette?=null,changed:(List<SavedGameLook>)->Unit={},
    modifier:Modifier=Modifier,onHostBack:((() -> Unit)?)->Unit={}
){
    val reduced=rhythmReduced()
    var looks by remember(context){mutableStateOf(GameLooks.all(context))}
    var extract by rememberSaveable {mutableStateOf(false)}
    val closeExtraction=remember{{extract=false}}
    val hostBack by rememberUpdatedState(onHostBack)
    DisposableEffect(extract){
        hostBack(if(extract)closeExtraction else null)
        onDispose{hostBack(null)}
    }
    BackHandler(extract){closeExtraction()}
    var draft by remember{mutableStateOf<SavedGameLook?>(null)}
    var deleting by remember{mutableStateOf<SavedGameLook?>(null)}
    var notice by remember{mutableStateOf<String?>(null)}
    var busy by remember{mutableStateOf(false)}
    val scope=rememberCoroutineScope()
    val paper=if(spectrum)RhythmSpectrum.Base else GameLooks.settingsPalette(selected,looks,adaptive,profile).screen
    val current=GameLooks.settingsPalette(selected,looks,adaptive,profile)
    val accent=if(spectrum)RhythmSpectrum.accent(current.accent) else current.accent
    val holder=rememberSaveableStateHolder()
    val artTracks=remember(tracks){tracks.filter{localCover(it)!=null}}
    val heading=if(extract){if(spectrum)"EXTRACT COLORS" else "Extract from song"}
        else if(spectrum)"THEME STUDIO" else "Theme editor"
    Column(modifier.fillMaxSize().background(paper),horizontalAlignment=Alignment.CenterHorizontally){
        ThemeStudioBar(tr(heading),accent,spectrum){if(extract)extract=false else close()}
        AnimatedContent(extract,modifier=Modifier.weight(1f).fillMaxWidth(),label="Theme Studio navigation",
            transitionSpec={
                if(reduced)EnterTransition.None.togetherWith(ExitTransition.None)
                else (slideInHorizontally(tween(360,easing=RhythmSpectrum.Motion)){if(targetState)it else -it/3}+fadeIn())
                    .togetherWith(slideOutHorizontally(tween(360,easing=RhythmSpectrum.Motion)){if(targetState)-it/3 else it}+fadeOut())
            }){showSongs->
            holder.SaveableStateProvider(showSongs){
                Box(Modifier.fillMaxSize(),contentAlignment=Alignment.TopCenter){
                    Column(Modifier.widthIn(max=620.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
                        verticalArrangement=Arrangement.spacedBy(8.dp)){
                        if(showSongs){
                            if(spectrum)StudioNote("Extraction uses the existing Adaptive algorithm.")
                            if(artTracks.isEmpty())StudioNote(if(spectrum)"No songs with artwork yet." else
                                "No songs with artwork yet. Add a cover to a song to extract its colors.")
                            for(track in artTracks)key(track.id){
                                val cover=localCover(track)
                                Row(Modifier.fillMaxWidth().rhythmTap(enabled=!busy&&looks.size<40,label=track.title){
                                    if(cover!=null&&!busy){
                                        busy=true
                                        scope.launch{
                                            val result=try{loadThemeCover(context,cover)}catch(e:CancellationException){throw e}
                                                catch(_:Exception){null}finally{busy=false}
                                            draft=GameLooks.studioRecord(track.title,result ?: GameLooks.settingsPalette("Adaptive",emptyList()))
                                        }
                                    }
                                }.background(if(spectrum)RhythmSpectrum.Surface else Color.White.copy(alpha=.08f)).padding(10.dp),
                                    verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)){
                                    Art(track,Modifier.size(if(spectrum)48.dp else 42.dp),RoundedCornerShape(if(spectrum)0.dp else 8.dp))
                                    Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)){
                                        Text(track.title,color=Color.White,fontSize=15.sp,fontWeight=FontWeight.Bold,maxLines=1,overflow=TextOverflow.Ellipsis)
                                        Text(track.artist,color=studioQuiet,fontSize=12.sp,maxLines=1,overflow=TextOverflow.Ellipsis)
                                    }
                                    SettingsGlyph(if(spectrum)GameSettingsGlyph.Arrow else GameSettingsGlyph.Appearance,accent,18.dp,spectrum)
                                }
                            }
                        }else{
                            if(spectrum){
                                Text(tr("MAGIC TILES / CUSTOMIZATION"),color=studioQuiet,fontSize=11.sp,fontWeight=FontWeight.Bold,letterSpacing=1.sp)
                                StudioHeading(tr("THEME STUDIO"),28)
                            }else StudioNote("Create")
                            val canCreate=looks.size<40&&!busy
                            StudioAction("New theme","add",accent,spectrum,canCreate){draft=GameLooks.studioRecord("New theme",current)}
                            StudioAction("Copy profile palette","profile",accent,spectrum,canCreate){
                                draft=GameLooks.studioRecord("Profile colors",GameLooks.settingsPalette("Profile Adaptive",looks,profile=profile))
                            }
                            StudioAction("Extract from song","music",accent,spectrum,canCreate){extract=true}
                            if(!spectrum)StudioNote("Extraction uses the existing Adaptive algorithm and preserves its complete palette. No audio analysis or network request is needed.")
                            Row(Modifier.fillMaxWidth().padding(top=12.dp),verticalAlignment=Alignment.CenterVertically){
                                if(spectrum)StudioHeading(tr("MY THEMES"),17) else StudioNote("Saved themes")
                                Spacer(Modifier.weight(1f))
                                if(spectrum)Text("${looks.size}/40",color=studioQuiet,fontSize=12.sp)
                            }
                            if(looks.isEmpty())StudioNote("Your saved themes will appear here.")
                            for(item in looks)key(item.id){
                                val picked="Custom:${item.id}".equals(selected,true)
                                Row(Modifier.fillMaxWidth().background(if(spectrum)RhythmSpectrum.Surface else Color.White.copy(alpha=.08f),
                                    RoundedCornerShape(if(spectrum)0.dp else 10.dp)).padding(8.dp),
                                    horizontalArrangement=Arrangement.spacedBy(6.dp),verticalAlignment=Alignment.CenterVertically){
                                    Row(Modifier.weight(1f).testTag("rhythm.theme-studio.pick."+item.id)
                                        .semantics{this.selected=picked}.rhythmTap(enabled=!busy,label=item.name){choose("Custom:${item.id}")},
                                        verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)){
                                        GameThemePalettePreview(item.palette,spectrum,Modifier.size(if(spectrum)72.dp else 62.dp,if(spectrum)54.dp else 44.dp))
                                        Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(4.dp)){
                                            Text(item.name,color=Color.White,fontSize=15.sp,fontWeight=FontWeight.Bold,maxLines=2,overflow=TextOverflow.Ellipsis)
                                            if(spectrum){
                                                Row(horizontalArrangement=Arrangement.spacedBy(4.dp)){
                                                    listOf(item.palette.accent,item.palette.deep,item.palette.screen).forEach{c->Box(Modifier.size(13.dp).background(c))}
                                                }
                                                if(picked)Text(tr("ACTIVE"),color=accent,fontSize=11.sp,fontWeight=FontWeight.Bold)
                                            }
                                        }
                                        if(picked&&!spectrum)GameAppearanceGlyph("checked",accent,15.dp)
                                    }
                                    StudioIconAction("edit",tr("Edit")+" "+item.name,Color.White,!busy,spectrum){draft=item}
                                    StudioIconAction("trash",tr("Delete")+" "+item.name,Color(1f,.18f,.28f),!busy,spectrum){deleting=item}
                                }
                            }
                            if(!spectrum)Text(tr("%lld/40 · Saved on this device").replace("%lld",looks.size.toString()),color=studioQuiet,fontSize=12.sp)
                        }
                    }
                }
            }
        }
    }
    draft?.let{original->key(original.id){
        ThemeDraftSheet(original,spectrum,enabled=!busy,cancel={draft=null}){record,apply->
            if(!busy){
                busy=true
                scope.launch{
                    val next=GameLooks.studioUpsert(GameLooks.all(context),record)
                    val success=next!=null&&GameLooks.storeStudio(context,next)
                    busy=false
                    if(success){
                        looks=next;draft=null
                        if(apply)choose("Custom:${record.id}")
                        changed(next)
                    }else notice="Could not save theme"
                }
            }
        }
    }}
    deleting?.let{item->
        ThemeConfirm(tr("Delete theme?"),tr("%@ will be removed from this device.").replace("%@",item.name),spectrum,accent,
            tr("Delete"),tr("Cancel"),dismiss={deleting=null}){
            deleting=null
            if(!busy){
                busy=true
                scope.launch{
                    val next=GameLooks.all(context).filterNot{it.id.equals(item.id,true)}
                    if(GameLooks.storeStudio(context,next)){
                        if("Custom:${item.id}".equals(selected,true))choose("Classic")
                        looks=next;changed(next)
                    }else notice="Could not delete the theme."
                    busy=false
                }
            }
        }
    }
    notice?.let{msg->
        // Display a persistence error once, without closing or applying the draft.
        ThemeConfirm(tr("Theme editor"),tr(msg),spectrum,accent,tr("OK"),null,dismiss={notice=null}){notice=null}
    }
}
private fun localCover(t:Track):Uri?=t.artworkUri?.let(Uri::parse)?.takeIf{it.scheme in setOf("file","content","android.resource")}
private suspend fun loadThemeCover(context:Context,uri:Uri):GamePalette? {
    val result=Coil.imageLoader(context).execute(ImageRequest.Builder(context).data(uri).size(64)
        .allowHardware(false).networkCachePolicy(CachePolicy.DISABLED).build())
    return (result.drawable as? android.graphics.drawable.BitmapDrawable)?.bitmap?.let(GameLooks::artwork)
}

@Composable private fun StudioHeading(title:String,sz:Int){
    Text(title,color=Color.White,fontSize=sz.sp,fontWeight=FontWeight.Black,fontStyle=FontStyle.Italic,
        modifier=Modifier.semantics{heading()})
}
@Composable private fun StudioNote(key:String){Text(tr(key),color=studioQuiet,fontSize=12.sp)}
@Composable private fun ThemeStudioBar(title:String,accent:Color,spectrum:Boolean,back:()->Unit){
    Row(Modifier.fillMaxWidth().heightIn(min=44.dp).padding(horizontal=16.dp),
        horizontalArrangement=Arrangement.spacedBy(8.dp),verticalAlignment=Alignment.CenterVertically){
        StudioIconAction("back",tr("Back"),accent,true,spectrum,back)
        Text(title,Modifier.weight(1f).semantics{heading()},color=Color.White,fontSize=17.sp,fontWeight=FontWeight.SemiBold,
            fontStyle=if(spectrum)FontStyle.Italic else FontStyle.Normal,maxLines=2,overflow=TextOverflow.Ellipsis)
        Spacer(Modifier.width(44.dp))
    }
}
@Composable private fun StudioAction(key:String,symbol:String,accent:Color,spectrum:Boolean,enabled:Boolean,act:()->Unit){
    val title=tr(key)
    Row(Modifier.fillMaxWidth().heightIn(min=if(spectrum)60.dp else 44.dp).testTag("rhythm.theme-studio.action."+key)
        .rhythmTap(enabled=enabled,label=title,onClick=act)
        .background(if(spectrum)RhythmSpectrum.Surface else Color.White.copy(alpha=.08f),RoundedCornerShape(if(spectrum)0.dp else 10.dp))
        .padding(8.dp),horizontalArrangement=Arrangement.spacedBy(12.dp),verticalAlignment=Alignment.CenterVertically){
        val alpha=if(enabled)1f else .45f
        Box(Modifier.size(44.dp).background(if(spectrum)RhythmSpectrum.Base else Color.Transparent),contentAlignment=Alignment.Center){
            SettingsGlyph(when(symbol){
                "add"->GameSettingsGlyph.Plus;"profile"->GameSettingsGlyph.Person;"music"->GameSettingsGlyph.Library
                else->GameSettingsGlyph.Appearance
            },accent.copy(alpha=alpha),22.dp,spectrum)
        }
        Text(title,Modifier.weight(1f),color=Color.White.copy(alpha=alpha),fontSize=15.sp,fontWeight=FontWeight.Bold)
        SettingsGlyph(GameSettingsGlyph.Arrow,accent.copy(alpha=alpha),18.dp,spectrum)
    }
}
@Composable private fun StudioIconAction(icon:String,label:String,ink:Color,enabled:Boolean,spectrum:Boolean,act:()->Unit){
    Box(Modifier.size(44.dp).rhythmTap(enabled=enabled,label=label,onClick=act),contentAlignment=Alignment.Center){
        SettingsGlyph(when(icon){
            "edit"->GameSettingsGlyph.Edit;"trash"->GameSettingsGlyph.Trash;"close"->GameSettingsGlyph.Close
            else->GameSettingsGlyph.Back
        },ink,18.dp,spectrum)
    }
}

@Composable internal fun GameThemePalettePreview(palette:GamePalette,spectrum:Boolean,modifier:Modifier=Modifier){
    Canvas(modifier.clip(RoundedCornerShape(if(spectrum)0.dp else 8.dp)).clearAndSetSemantics{}){
        val w=size.width;val h=size.height;if(w<=0f||h<=0f)return@Canvas
        drawRect(Brush.linearGradient(palette.board,Offset.Zero,Offset(w,h)))
        val lane=w/4
        for(i in 1..3)drawRect(Color.White.copy(alpha=.25f),Offset(lane*i,0f),Size(1.dp.toPx(),h))
        val shapes=listOf(Triple(.06f,.42f,.43f),Triple(1.06f,.12f,.70f),Triple(2.06f,.30f,.52f))
        val fills=listOf(palette.tile,palette.hold,palette.slide)
        shapes.forEachIndexed{i,(x,y,extent)->
            val py=h*y
            drawRect(Brush.verticalGradient(fills[i],startY=py,endY=py+h*extent),Offset(x*lane,py),Size(lane*.88f,h*extent))
        }
    }
}

/** Full iOS draft content (13 separately expandable groups, every RGBA stop, 200/180 proof).
 * Android hosts the Swift .sheet's application content; platform modal system chrome is not claimed identical. */
@Composable internal fun ThemeDraftSheet(initial:SavedGameLook,spectrum:Boolean,enabled:Boolean,cancel:()->Unit,
    save:(SavedGameLook,Boolean)->Unit){
    var name by rememberSaveable(initial.id){mutableStateOf(initial.name)}
    var palette by remember(initial.id){mutableStateOf(initial.palette)}
    var opened by rememberSaveable(initial.id){mutableIntStateOf(0)}
    var pick by remember(initial.id){mutableStateOf<Pair<Int,Int>?>(null)}
    val accent=if(spectrum)RhythmSpectrum.accent(palette.accent) else palette.accent
    val reduced=rhythmReduced()
    val valid=name.isNotBlank()&&enabled
    Dialog(onDismissRequest={if(enabled)cancel()},properties=DialogProperties(usePlatformDefaultWidth=false,decorFitsSystemWindows=false)){
        Column(Modifier.fillMaxSize().systemBarsPadding().padding(top=12.dp).clip(RoundedCornerShape(topStart=12.dp,topEnd=12.dp))
            .background(if(spectrum)RhythmSpectrum.Base else Color(0xFF1C1C1E)),horizontalAlignment=Alignment.CenterHorizontally){
            Row(Modifier.fillMaxWidth().height(44.dp).padding(horizontal=16.dp),verticalAlignment=Alignment.CenterVertically){
                val label=tr("Cancel")
                Box(Modifier.heightIn(min=44.dp).rhythmTap(enabled,label,onClick=cancel),contentAlignment=Alignment.Center){
                    Text(label,color=accent,fontSize=15.sp)
                }
                Text(tr(if(spectrum)"EDIT THEME" else "Edit theme"),Modifier.weight(1f).padding(start=12.dp),
                    color=Color.White,fontSize=17.sp,fontWeight=FontWeight.SemiBold)
            }
            Column(Modifier.weight(1f).widthIn(max=620.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
                verticalArrangement=Arrangement.spacedBy(12.dp)){
                if(spectrum)StudioHeading(tr("EDIT THEME"),28) else StudioNote("Preview")
                GameThemePalettePreview(palette,spectrum,Modifier.fillMaxWidth().height(if(spectrum)200.dp else 180.dp))
                Row(Modifier.fillMaxWidth().background(Brush.horizontalGradient(palette.menu),RoundedCornerShape(if(spectrum)0.dp else 8.dp)).padding(12.dp),
                    verticalAlignment=Alignment.CenterVertically){
                    Text(tr("Accent"),color=palette.accent,fontSize=17.sp,fontWeight=FontWeight.SemiBold)
                    Spacer(Modifier.weight(1f));Text(tr("Menu"),color=Color.White,fontSize=17.sp,fontWeight=FontWeight.SemiBold)
                }
                BasicTextField(name,{name=it.take(512)},Modifier.fillMaxWidth().heightIn(min=44.dp).testTag("rhythm.theme.name"),
                    singleLine=true,textStyle=TextStyle(color=Color.White,fontSize=17.sp),cursorBrush=SolidColor(accent),
                    decorationBox={field->
                        Box(Modifier.fillMaxWidth().heightIn(min=44.dp).background(RhythmSpectrum.Surface).padding(12.dp),
                            contentAlignment=Alignment.CenterStart){
                            if(name.isEmpty())Text(tr("Theme name"),color=studioQuiet,fontSize=17.sp)
                            field()
                        }
                    })
                if(spectrum)StudioHeading(tr("PALETTE"),17) else StudioNote("Palette")
                for((group,title) in GameLooks.names.withIndex())key(group){
                    val expanded=(opened and (1 shl group))!=0
                    Column(Modifier.fillMaxWidth().background(if(spectrum)RhythmSpectrum.Surface else Color.White.copy(alpha=.06f)).padding(12.dp)){
                        Row(Modifier.fillMaxWidth().heightIn(min=24.dp).testTag("rhythm.theme.group."+group)
                            .rhythmTap{opened=opened xor (1 shl group)},verticalAlignment=Alignment.CenterVertically){
                            Text(tr(title),Modifier.weight(1f),color=Color.White,fontSize=15.sp,fontWeight=FontWeight.Bold)
                            SettingsGlyph(if(expanded)GameSettingsGlyph.Down else GameSettingsGlyph.Forward,accent,14.dp,spectrum)
                        }
                        AnimatedVisibility(expanded,enter=if(reduced)EnterTransition.None else expandVertically()+fadeIn(),
                            exit=if(reduced)ExitTransition.None else shrinkVertically()+fadeOut()){
                            Column(verticalArrangement=Arrangement.spacedBy(4.dp)){
                                palette.stops[group].forEachIndexed{stop,c->
                                    val label=if(palette.stops[group].size==1)tr("Color") else tr("Stop %lld").replace("%lld",(stop+1).toString())
                                    Row(Modifier.fillMaxWidth().heightIn(min=44.dp).padding(horizontal=8.dp)
                                        .testTag("rhythm.theme.stop."+group+"."+stop).rhythmTap(label=label){pick=group to stop},
                                        verticalAlignment=Alignment.CenterVertically){
                                        Text(label,Modifier.weight(1f),color=Color.White,fontSize=15.sp)
                                        ColorStopSwatch(c,Modifier.size(27.dp))
                                    }
                                }
                            }
                        }
                    }
                }
                StudioSave(tr(if(spectrum)"SAVE & APPLY" else "Save & apply"),accent,spectrum,valid,true){save(initial.copy(name=GameLooks.studioName(name),palette=palette),true)}
                StudioSave(tr("Save without applying"),accent,spectrum,valid,false){save(initial.copy(name=GameLooks.studioName(name),palette=palette),false)}
            }
        }
    }
    pick?.let{(g,i)->
        ThemeStopPanel(palette.stops[g][i],spectrum,accent,{pick=null}){color->
            val value=GameLooks.studioQuantized(color)
            palette=GamePalette(palette.stops.mapIndexed{row,stops->if(row!=g)stops else stops.mapIndexed{slot,c->if(slot==i)value else c}})
        }
    }
}

@Composable private fun StudioSave(title:String,accent:Color,spectrum:Boolean,enabled:Boolean,primary:Boolean,save:()->Unit){
    val fill=if(primary)accent else RhythmSpectrum.Surface
    val ink=if(primary)RhythmSpectrum.ink(accent) else Color.White
    Row(Modifier.fillMaxWidth().heightIn(min=if(primary)52.dp else 44.dp).testTag(if(primary)"rhythm.theme.save-apply" else "rhythm.theme.save-only")
        .rhythmTap(enabled,label=title,onClick=save)
        .background(fill.copy(alpha=if(enabled)1f else .40f),if(spectrum&&primary)RhythmSlant(0f,.20f) else RoundedCornerShape(if(spectrum)0.dp else 8.dp))
        .padding(horizontal=14.dp),horizontalArrangement=if(primary)Arrangement.Start else Arrangement.Center,verticalAlignment=Alignment.CenterVertically){
        Text(title,if(primary)Modifier.weight(1f) else Modifier,color=ink,fontSize=15.sp,fontWeight=FontWeight.Bold,
            fontStyle=if(spectrum&&primary)FontStyle.Italic else FontStyle.Normal)
        if(primary)SettingsGlyph(GameSettingsGlyph.Arrow,ink,18.dp,spectrum)
    }
}
@Composable private fun ColorStopSwatch(c:Color,modifier:Modifier){
    Canvas(modifier.clip(RoundedCornerShape(percent=50))){
        val unit=size.width/4
        for(y in 0..3)for(x in 0..3)drawRect(if((x+y)%2==0)Color.White else Color.Gray,Offset(unit*x,unit*y),Size(unit,unit))
        drawRect(c)
        drawCircle(Color.White.copy(alpha=.65f),size.minDimension*.46f,style=Stroke(1.dp.toPx()))
    }
}
@Composable private fun ThemeStopPanel(color:Color,spectrum:Boolean,accent:Color,close:()->Unit,change:(Color)->Unit){
    // Swift delegates the swatch's system modal to UIColorPicker. Android has
    // no equivalent system color activity, so preserve the RGBA contract with
    // explicit editable channels instead of claiming native iOS picker parity.
    Dialog(onDismissRequest=close,properties=DialogProperties(usePlatformDefaultWidth=false)){
        Column(Modifier.widthIn(max=440.dp).fillMaxWidth().padding(16.dp)
            .background(if(spectrum)RhythmSpectrum.Surface else Color(0xFF2C2C2E),RoundedCornerShape(if(spectrum)0.dp else 14.dp))
            .padding(16.dp),verticalArrangement=Arrangement.spacedBy(6.dp)){
            Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                ColorStopSwatch(color,Modifier.size(36.dp))
                Text(tr("Color"),Modifier.weight(1f).padding(horizontal=12.dp),color=Color.White,fontSize=17.sp,fontWeight=FontWeight.Bold)
                StudioIconAction("close",tr("Close"),accent,true,spectrum,close)
            }
            listOf("Red" to color.red,"Green" to color.green,"Blue" to color.blue,"Opacity" to color.alpha).forEachIndexed{i,(name,value)->
                val label=when(name){"Red"->androidColorLabel(name,"Красный");"Green"->androidColorLabel(name,"Зелёный")
                    "Blue"->androidColorLabel(name,"Синий");else->tr(name)}
                Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween){
                    Text(label,color=Color.White,fontSize=15.sp)
                    Text((value*255).roundToInt().toString(),color=studioQuiet,fontSize=13.sp)
                }
                GameAppearanceSlider(label,value,spectrum,accent,step=1f/255){v->
                    change(when(i){0->color.copy(red=v);1->color.copy(green=v);2->color.copy(blue=v);else->color.copy(alpha=v)})
                }
            }
            StudioSave(tr("Done"),accent,spectrum,true,true,close)
        }
    }
}
@Composable private fun androidColorLabel(en:String,ru:String):String =
    if(androidx.compose.ui.platform.LocalConfiguration.current.locales[0].language=="ru")ru else en

@Composable private fun ThemeConfirm(title:String,detail:String,spectrum:Boolean,accent:Color,confirm:String,cancel:String?,
    dismiss:()->Unit,choose:()->Unit){
    Dialog(onDismissRequest=dismiss){
        Column(Modifier.fillMaxWidth().background(if(spectrum)RhythmSpectrum.Surface else Color(0xFF2C2C2E),
            RoundedCornerShape(if(spectrum)0.dp else 14.dp)).padding(16.dp),verticalArrangement=Arrangement.spacedBy(12.dp)){
            Text(title,color=Color.White,fontSize=17.sp,fontWeight=FontWeight.Bold)
            Text(detail,color=studioQuiet,fontSize=15.sp)
            StudioSave(confirm,accent,spectrum,true,true,choose)
            if(cancel!=null)StudioSave(cancel,accent,spectrum,true,false,dismiss)
        }
    }
}
