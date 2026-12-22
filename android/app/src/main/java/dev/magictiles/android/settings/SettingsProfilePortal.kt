package dev.magictiles.android.settings

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.*
import androidx.compose.foundation.*
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.GenericShape
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.draw.*
import androidx.compose.ui.geometry.*
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.layout.*
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.*
import androidx.compose.ui.text.font.*
import androidx.compose.ui.unit.*
import org.json.JSONObject
import java.text.BreakIterator
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import androidx.compose.ui.platform.LocalConfiguration

internal data class ProfilePortalBinding(
    val editorial:Boolean,
    val entrance:Float,
    val hideAvatar:Boolean,
    val onAvatarBounds:(LayoutCoordinates)->Unit,
)
private val profileCloseEasing=CubicBezierEasing(.16f,.76f,.25f,1f)

@Composable internal fun SettingsProfilePortal(
    profile:JSONObject?,requested:Boolean,sourceInRoot:ProfileAnchor?,rootOrigin:Offset,reduced:Boolean,editorial:Boolean,
    restoredOpen:Boolean,onClose:()->Unit,onClosed:()->Unit,
    content:@Composable (ProfilePortalBinding)->Unit,
) {
    val startOpen=restoredOpen||(reduced&&requested)
    var position by remember{mutableFloatStateOf(if(startOpen)1f else 0f)}
    var entrance by remember{mutableFloatStateOf(position)}
    var ring by remember{mutableFloatStateOf(position)}
    var impulse by remember{mutableFloatStateOf(0f)}
    var destination by remember{mutableStateOf<ProfileAnchor?>(null)}
    val close by rememberUpdatedState(onClose)
    val closed by rememberUpdatedState(onClosed)
    val src=sourceInRoot?.let{it.copy(x=it.x-rootOrigin.x,y=it.y-rootOrigin.y)}
    LaunchedEffect(requested,reduced) {
        if(requested){
            if(reduced){position=1f;entrance=1f;ring=1f;impulse=0f}
            else if(position<1f) {
                // Match Swift: let the full-size destination report its true
                // avatar bounds before animating. One frame is the fallback.
                if(destination==null)withFrameNanos{it}
                val from=position
                animate(0f,1f,animationSpec=tween(PROFILE_OPEN_MILLIS,easing=LinearEasing)){phase,_->
                    position=from+(1-from)*profileOpenPosition(phase)
                    entrance=phase;ring=phase
                    impulse=profileElasticImpulse(phase)
                }
                position=1f;entrance=1f;ring=1f;impulse=0f
            }
        }else{
            val from=position
            val impulseStart=impulse
            val ringStart=ring
            if(!reduced&&from>0f)animate(from,0f,animationSpec=tween(PROFILE_CLOSE_MILLIS,easing=profileCloseEasing)){phase,_->
                position=phase
                impulse=impulseStart*(phase/from)
                ring=ringStart*(phase/from)
            }
            position=0f;impulse=0f;ring=0f
            closed()
        }
    }
    BackHandler{close()}
    BoxWithConstraints(Modifier.fillMaxSize().testTag("settings.profile.portal")) {
        val width=constraints.maxWidth.toFloat()
        val height=constraints.maxHeight.toFloat()
        // Keeping the existing root scroll mounted avoids layout jumps when
        // returning; only this mask, not the profile layout, ever scales.
        val ready=requested&&position>=1f
        val target=destination
        val flying=!reduced&&!ready&&profile!=null&&src!=null&&src.visibleIn(width,height)&&
            (requested||target?.visibleIn(width,height)==true)
        val frame=profilePortalFrame(src,width,height,position)
        Box(Modifier.fillMaxSize().graphicsLayer{alpha=frame.opacity}.drawWithContent{
            val rect=frame.bounds
            val window=Path().apply{addRoundRect(RoundRect(rect.x,rect.y,rect.x+rect.width,rect.y+rect.height,CornerRadius(frame.corner)))}
            clipPath(window){this@drawWithContent.drawContent()}
        }.then(if(ready)Modifier else Modifier.clearAndSetSemantics{})){
            content(ProfilePortalBinding(editorial,entrance,flying){c->
                val p=c.positionInRoot()
                destination=ProfileAnchor(p.x-rootOrigin.x,p.y-rootOrigin.y,c.size.width.toFloat(),c.size.height.toFloat())
            })
        }
        if(flying){
            val pose=profileAvatarFlight(src,target?:src,position,impulse)
            val actual=with(androidx.compose.ui.platform.LocalDensity.current){pose.side.toDp()}
            val density=androidx.compose.ui.platform.LocalDensity.current
            // Center one visual avatar in the flight overlay. A fixed circular
            // crop survives both the reveal and reversal.
            val left=with(density){pose.cx.toDp()}-actual/2
            val top=with(density){pose.cy.toDp()}-actual/2
            ProfileHeroAvatar(profile,actual,ring,profileAccent(profile),Modifier.offset(x=left,y=top)
                .clearAndSetSemantics{testTag="settings.profile.avatar.flight"})
        }
        if(!ready)Box(Modifier.matchParentSize().clickable(remember{MutableInteractionSource()},indication=null){}.clearAndSetSemantics{})
    }
}

@Composable private fun profileAccent(profile:JSONObject?):Color {
    val k=skin()
    val hex=remember(profile){runCatching{JSONObject(profile?.getString("appearance").orEmpty()).getString("primary")}.getOrNull()}
    val color=hex?.let{runCatching{Color(android.graphics.Color.parseColor(it))}.getOrNull()}?:k.accent
    val luma=.2126f*color.red+.7152f*color.green+.0722f*color.blue
    return lerp(color,Color.White,((.68f-luma)/(1-luma).coerceAtLeast(.01f)).coerceAtLeast(0f))
}
@Composable private fun ProfileHeroAvatar(profile:JSONObject?,diameter:Dp,phase:Float,accent:Color,modifier:Modifier=Modifier,
    imageModifier:Modifier=Modifier){
    Box(modifier.size(diameter),contentAlignment=Alignment.Center){
        val t=((phase-.18f)/.56f).coerceIn(0f,1f)
        val scale=diameter.value/112f
        Canvas(Modifier.requiredSize(diameter+10.dp*scale)){
            val stroke=(1.5.dp*scale).toPx()
            val radius=(size.minDimension*.5f-stroke*.5f)*(.82f+.18f*profileOvershoot(t))
            if(radius>0f)drawCircle(accent.copy(alpha=.85f*profileEase(t)),radius,style=Stroke(stroke))
        }
        WeeklyProfileAvatar(profile,diameter,0.dp,modifier=imageModifier)
    }
}

@Composable internal fun EmbeddedProfileToolbar(label:String,editorial:Boolean,initialProgress:Float,close:()->Unit) =
    EmbeddedProfileToolbar(label,editorial,initialProgress,false,close)

@Composable internal fun EmbeddedProfileToolbar(label:String,editorial:Boolean,initialProgress:Float,guest:Boolean,close:()->Unit) {
    val k=skin();val masthead=editorial&&!guest
    Box(Modifier.fillMaxWidth().background(if(editorial)Color(0xff111310) else if(guest)Color.Transparent else k.base),contentAlignment=Alignment.Center){
        Row(Modifier.widthIn(max=580.dp).fillMaxWidth().height(if(guest&&!editorial)44.dp else 60.dp).padding(horizontal=if(guest&&!editorial)0.dp else 20.dp),
            horizontalArrangement=Arrangement.spacedBy(8.dp),verticalAlignment=Alignment.CenterVertically){
            val closeLabel=tr("Close profile")
            Box(Modifier.size(44.dp).clickable(onClick=close).semantics{contentDescription=closeLabel},contentAlignment=Alignment.Center){
                WeeklyMark(WeeklyGlyph.Left,k.ink,Modifier.size(17.dp))
            }
            Column(Modifier.weight(1f).alpha(profileEase((initialProgress/.45f).coerceIn(0f,1f))),
                horizontalAlignment=if(masthead)Alignment.Start else Alignment.CenterHorizontally){
                if(masthead)Text("MAGIC TILES / SPECTRUM",color=k.muted,fontSize=11.sp,letterSpacing=1.sp,fontWeight=FontWeight.Bold,maxLines=1)
                Text(tr(label).let{if(masthead)it.uppercase()else it},Modifier.semantics{heading()},color=k.ink,
                    fontSize=(if(masthead)25 else 22).sp,fontWeight=if(masthead)FontWeight.Black else FontWeight.Bold,
                    fontStyle=if(masthead)FontStyle.Italic else FontStyle.Normal,maxLines=1)
            }
            Spacer(Modifier.width(44.dp))
        }
    }
}

@Composable internal fun EmbeddedProfileIdentity(profile:JSONObject,motion:ProfilePortalBinding,weekly:WeeklyDoorway?=null,edit:(()->Unit)?=null) {
    val accent=profileAccent(profile)
    val k=skin()
    val nick=profile.optString("nickname")
    val handle=profile.optString("username")
    val dateLocale=LocalConfiguration.current.locales[0]
    val created=profile.optLong("createdMs",0)
    val date=remember(created,dateLocale){
        if(created<=0)null else runCatching{DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(dateLocale)
            .format(Instant.ofEpochMilli(created).atZone(ZoneId.systemDefault()).toLocalDate())}.getOrNull()
    }
    @Composable fun face(){
        ProfileHeroAvatar(profile,112.dp,motion.entrance,accent,
            Modifier.padding(5.dp).alpha(if(motion.hideAvatar||weekly?.hideLaunchedAvatar==true)0f else 1f),
            imageModifier=Modifier.onGloballyPositioned(motion.onAvatarBounds)
                .then(weekly?.avatarBounds?:Modifier).testTag("settings.profile.avatar.destination"))
    }
    @Composable fun copy(){
        PortraitHeroText(nick,motion.entrance,.09f,if(motion.editorial)48.dp else 42.dp,
            TextStyle(fontSize=(if(motion.editorial)40 else 32).sp,fontWeight=FontWeight.Black,
                fontStyle=if(motion.editorial)FontStyle.Italic else FontStyle.Normal),Color.White,motion.editorial)
        PortraitHeroText("@"+handle,motion.entrance,.19f,if(motion.editorial)23.dp else 24.dp,
            TextStyle(fontSize=15.sp),accent,motion.editorial)
        if(date!=null)Text(tr("Joined %@").replace("%@",date),color=k.muted,fontSize=12.sp,maxLines=1,
            modifier=Modifier.alpha(profileEase((motion.entrance-.18f)/.40f)))
        if(motion.editorial&&edit!=null){
            val blade=GenericShape{size,_->
                moveTo(0f,0f);lineTo(size.width,0f);lineTo(size.width-size.height*.13f,size.height);lineTo(0f,size.height);close()
            }
            val ink=Color(0xff131613)
            Row(Modifier.heightIn(min=44.dp).alpha(profileEase((motion.entrance-.17f)/.42f))
                .background(accent,blade).clickable(onClick=edit).padding(horizontal=13.dp),
                horizontalArrangement=Arrangement.spacedBy(6.dp),verticalAlignment=Alignment.CenterVertically){
                Canvas(Modifier.size(12.dp)){
                    val w=size.width;val h=size.height
                    val path=Path().apply{
                        moveTo(w*.16f,h*.63f);lineTo(w*.75f,h*.06f);lineTo(w*.94f,h*.25f)
                        lineTo(w*.36f,h*.83f);lineTo(w*.10f,h*.90f);close()
                    }
                    drawPath(path,ink)
                }
                Text(tr("Edit profile").uppercase(),fontSize=12.sp,fontStyle=FontStyle.Italic,fontWeight=FontWeight.Black,color=ink,maxLines=1)
            }
        }
    }
    if(motion.editorial)Column(Modifier.fillMaxWidth().padding(vertical=10.dp)){
        Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)){
            Column(Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(5.dp)){copy()}
            face()
        }
        Spacer(Modifier.height(20.dp))
        Box(Modifier.fillMaxWidth().height(1.dp).background(Color.White.copy(alpha=.18f)))
    }else Column(Modifier.fillMaxWidth(),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(9.dp)){
        face();copy()
    }
}

@Composable private fun PortraitHeroText(value:String,progress:Float,delay:Float,height:Dp,style:TextStyle,ink:Color,leading:Boolean){
    if(value.isBlank()){Spacer(Modifier.height(height));return}
    val locale=LocalConfiguration.current.locales[0]
    val chars=remember(value,locale){
        val it=BreakIterator.getCharacterInstance(locale).apply{setText(value)}
        buildList{
            var at=it.first()
            while(true){val next=it.next();if(next==BreakIterator.DONE)break;add(value.substring(at,next));at=next}
        }
    }
    val measurer=rememberTextMeasurer(cacheSize=32)
    val glyphs=remember(chars,style,measurer){chars.map{measurer.measure(it,style=style,maxLines=1,softWrap=false)}}
    Canvas(Modifier.fillMaxWidth().height(height).clipToBounds().semantics{contentDescription=value}){
        val width=glyphs.sumOf{it.size.width}.toFloat().coerceAtLeast(1f)
        val h=(glyphs.maxOfOrNull{it.size.height}?:1).toFloat().coerceAtLeast(1f)
        val scale=(size.width/width).coerceAtMost(1f)
        var x=0f
        withTransform({
            translate(if(leading)0f else (size.width-width*scale)/2f,(size.height-h*scale)/2f)
            scale(scale,scale,Offset.Zero)
        }){
            val spread=((glyphs.size-1).coerceAtLeast(0)*.022f).coerceAtMost(.15f)
            glyphs.forEachIndexed{i,g->
                val start=delay*.72f+spread*i/(glyphs.size-1).coerceAtLeast(1)
                val p=((progress-start)/.40f).coerceIn(0f,1f)
                if(p>0f){
                    val offset=(1-profileOvershoot(p,.09f))*(h+6.dp.toPx())
                    drawText(g,color=ink,topLeft=Offset(x,(h-g.size.height)/2f+offset),alpha=profileEase(p/.60f))
                }
                x+=g.size.width
            }
        }
    }
}
