package dev.magictiles.android.game

import kotlin.math.*

/** Pinned Native/MusicMotionRenderer geometry in its 360 x 780 logical space. */
internal object NativeMotionGeometry {
    data class Shape(var x:Double,var y:Double,var w:Double,var h:Double,var diamond:Double=0.0,var fill:Double=.7,
        var stroke:Double=.8,var ink:Double=0.0,var alpha:Double=1.0,var depth:Double=0.0,var tilt:Double=0.0,var face:Double=0.0,val card:Int=-1)
    data class Point(val x:Double,val y:Double)
    data class Ribbon(val start:Point,val c1:Point,val c2:Point,val end:Point,val ink:Int,val opacity:Double,val width:Double)
    data class Scene(val ribbons:List<Ribbon>,val layers:List<Shape>,val opacity:Double,val line:Double)
    private fun mix(a:Double,b:Double,p:Double)=a+(b-a)*p
    private fun unit(x:Double)=x.coerceIn(0.0,1.0)
    private fun ease(x:Double)=NativeMotionScore.ease(x)
    private fun blend(a:Shape,b:Shape,x:Double)=Shape(mix(a.x,b.x,x),mix(a.y,b.y,x),mix(a.w,b.w,x),mix(a.h,b.h,x),
        mix(a.diamond,b.diamond,x),mix(a.fill,b.fill,x),mix(a.stroke,b.stroke,x),mix(a.ink,b.ink,x),mix(a.alpha,b.alpha,x),
        mix(a.depth,b.depth,x),mix(a.tilt,b.tilt,x),mix(a.face,b.face,x))
    private val signs=doubleArrayOf(-1.0,1.0)
    private val edges=buildList {
        val fills=doubleArrayOf(.64,.35,.08,.04,.48)
        for(s in signs)for(r in 0..4)for(j in 0..3)add(Shape(-135.0+j*90,s*(390-(r+.5)*31.2),90.15,31.35,
            fill=fills[r],stroke=if(r==2||r==3).65 else .18,ink=if(r==1)1.0 else (j%3).toDouble(),alpha=.8))
    }
    private fun layout(mode:Int):List<Shape>{
        val a=ArrayList<Shape>(40)
        fun add(x:Double,y:Double,w:Double,h:Double,f:Double=.7,d:Double=0.0){a+=Shape(x,y,w,h,d,f,.85,(a.size%3).toDouble())}
        when(mode){
            0->for(q in 0..3){
                val x=cos(q*PI/2);val y=sin(q*PI/2)
                add(x*74,y*74,48.0,48.0,.9);add(x*123-y*34,y*123+x*34,42.0,26.0,.02)
                add(x*58-y*63,y*58+x*63,23.0,35.0,.9);add(x*103+y*41,y*103-x*41,15.0,15.0)
                add(x*145,y*145,26.0,48.0,0.0);add(x*110-y*74,y*110+x*74,12.0,12.0,.1,1.0)
            }
            1->for(s in signs){
                for(j in 0..3){
                    val n=j.toDouble()
                    add(s*(40+n*28),(n-1.5)*35,30.0,108-n*19,if(j%2==0).87 else .1)
                    add((n-1.5)*34,s*(83+n*22),48+n*8,16.0)
                }
                for(j in 0..3)add(s*(22+j*38),s*(28+j*36),12.0,23.0,0.0)
            }
            2->for(j in 0..2)for(q in 0..3){
                val v=PI/4+q*PI/2;val r=46.0+j*53;val d=65.0+j*34
                add(cos(v)*r,sin(v)*r,50.0-j*11,50.0-j*11,if(j==1).03 else .85,1.0)
                add(cos(v+PI/4)*d,sin(v+PI/4)*d,26.0,26.0,0.0,1.0)
            }
            3->for(y in -2..2)for(x in -2..2)if(x!=0||y!=0){
                val r=abs(x)+abs(y)
                add(x*51.0,y*54.0,if((x+y+8)%3==0)37.0 else 27.0,if((x-y+8)%3==0)43.0 else 29.0,if(r%3==0)0.0 else .82)
            }
            4->for(q in 0..3){
                val x=cos(q*PI/2);val y=sin(q*PI/2)
                for(j in 0..2){val n=j.toDouble()
                    add(x*(50+37*n)-y*(n-1)*32,y*(50+37*n)+x*(n-1)*32,if(q%2==0)65.0 else 12.0,if(q%2==0)12.0 else 65.0,if(j==1).04 else .85)
                    add(x*(72+26*n)+y*45,y*(72+26*n)-x*45,if(q%2==0)49.0 else 4.0,if(q%2==0)4.0 else 49.0)
                }
            }
            5->for(s in signs){
                for(j in 0..4){val n=j.toDouble()
                    add(s*(38+n*17),(n-2)*62,58-n*5,30+n*3,if(j%3==1).03 else .85,(j%2).toDouble())
                    add(s*(81+n*12),(n-2)*40-18,22.0,26.0,0.0)
                }
                add(s*50,-110.0,16.0,30.0,.7,1.0);add(s*50,110.0,27.0,17.0,.07)
            }
            else->{
                for(j in 0..20)a+=Shape(0.0,0.0,40.0,40.0,fill=.95,ink=(j%3).toDouble(),face=1.0,card=j)
                for(j in 0..6){val n=(j-3).toDouble();add(n*34,-n*30,13.0+j%3*8,13.0+j%3*8,if(j%3==0).65 else 0.0,(j%2).toDouble())}
            }
        }
        if(mode<6){
            add(0.0,0.0,if(mode==1)98.0 else 69.0,if(mode==5)84.0 else 69.0,.015,if(mode==2)1.0 else 0.0)
            add(0.0,0.0,26.0,26.0,.9,if(mode==2)1.0 else 0.0);add(-24.0,0.0,5.0,21.0);add(24.0,0.0,5.0,21.0)
        }
        for(s in signs)for(j in 0..5){
            val side=if(j%2==0)-1 else 1;val l=(j/2).toDouble()
            var x=side*(27+l*21);var w=26-l*3;var h=w;var sh=0.0;var fl=.62
            when(mode){
                1->{x=side*(45-l*12);w=15.0;h=53-l*6}
                2->{x=side*(25+l*25);w=34-l*4;h=w;sh=1.0;fl=.05}
                3->{x=side*(38+l*13);w=28.0;h=26.0}
                4->{w=if(j/2%2==0)6.0 else 40.0;h=if(j/2%2==0)43.0 else 5.0}
                5->{x=side*(68-l*18);w=36-l*4;h=20+l*9;sh=(j/2%2).toDouble()}
            }
            add(x,s*(186+l*59),w,h,fl,sh);a.last().alpha=.65-l*.1
        }
        return edges.map{source->
            val i=a.indices.minBy{k->
                val v=a[k];val angle=v.card*2*PI/21
                val dx=source.x-(if(v.card>=0)sin(angle)*112 else v.x)
                val dy=source.y-(if(v.card>=0)-sin(angle)*128 else v.y)
                dx*dx+dy*dy
            }
            a.removeAt(i)
        }
    }
    private val layouts=(0..6).map(::layout)
    private val profiles=arrayOf(doubleArrayOf(54.0,105.0,42.0),doubleArrayOf(95.0,70.0,30.0),doubleArrayOf(120.0,44.0,75.0),
        doubleArrayOf(82.0,82.0,48.0),doubleArrayOf(38.0,95.0,85.0),doubleArrayOf(125.0,35.0,78.0),doubleArrayOf(122.0,88.0,38.0))
    private fun pose(base:Shape,i:Int,f:NativeMotionFrame):Shape{
        val a=base.copy()
        val strength=unit(f.strength);val bass=unit(f.bass);val high=unit(f.percussion);val melody=unit(f.melody);val sustain=unit(f.sustain)
        val time=f.motionTime;val drive=unit(f.drive);val impact=unit(f.impact)
        val move=.60+drive*.55;val salt=(f.seed%10007uL).toDouble()*.001
        val phase=i*2.399963+salt;val drift=sin(time*(.95+i%5*.16)+phase);val wave=sin(time*2.1+phase*.71)
        if(a.card>=0){
            val orbit=(a.card+f.turn*1.8+time*2.4)/21
            val frac=orbit-floor(orbit);val t=frac*2*PI-PI
            val front=(1+cos(t))/2;val feature=max(0.0,cos(t*1.2)).pow(6)
            val fan=.83+drive*.13+bass*.15+impact*.22+.07*sin(time*1.7)
            a.x=(112*sin(t)+24*cos(t))*fan;a.y=(-128*sin(t)+48*cos(t)-16)*fan;a.depth=cos(t)*84+sin(t)*14
            a.tilt=sin(t)*.75;a.w=(16+feature*50+front*6)*(1+bass*.12);a.h=a.w
            a.fill=.65+feature*.3;a.alpha=(.23+front*.72)*ease(min(frac,1-frac)/.07);a.face=.45+feature*.55
            return a
        }
        val gain=when(i%4){0->bass;1->high;2->melody;else->sustain}
        val local=ease(unit(strength*(.6+i%5*.1)+gain*.4))
        val reach=.87+.09*drive+.17*drift*move+.26*bass+.14*gain*local+.25*impact
        val norm=max(1.0,hypot(a.x,a.y));val bend=13*wave*move+i%4*4*local*melody
        val x=a.x;val y=a.y;a.x=x*reach-y/norm*bend+7*drift;a.y=y*reach+x/norm*bend+9*wave
        val stretch=1+.23*wave+.58*sustain+.25*high*local;val scale=.86+drive*.09+.19*drift*move+.24*gain+.18*impact
        a.w*=scale*(if(i%2==0)stretch else 1/sqrt(stretch));a.h*=scale*(if(i%2==0)1/sqrt(stretch) else stretch)
        a.diamond=mix(a.diamond,1-a.diamond,unit(.28*(.5+.5*wave)+melody*local*.45))
        a.fill*=.68+.20*drift+.12*strength;a.stroke*=.78+.22*high;a.alpha*=.85+.15*wave
        return a
    }
    fun scene(f:NativeMotionFrame,density:Double):Scene?{
        val enter=ease(f.entryAge/.22);val reveal=ease((f.entryAge-.22)/.55)
        val collect=ease(f.exit*1.5);val retract=ease((f.exit-.65)/.35);val open=reveal*(1-collect)
        val opacity=unit(density)*f.visibility*(.38+.18*f.drive+.10*f.impact)
        if(opacity<.001)return null
        val morph=ease(f.phase)
        val profile=DoubleArray(3){mix(profiles[f.previousStyle][it],profiles[f.style][it],morph)}
        val flow=opacity*open*(.48+.17*f.drive+.12*f.impact)
        val ribbons=buildList{
            if(flow>.001)for(sign in signs)for(side in signs)for(j in 0..3){
                val gap=(j-1.5)*(8+f.bass*4);val phase=f.motionTime*1.35+j*.24+sign*.6
                val sway=(sin(phase)*10+f.melody*12)*side
                val start=Point(side*(98+gap),sign*390)
                val end=Point(side*(mix(98.0,profile[2],open)+gap*.45),sign*mix(390.0,88.0,open))
                add(Ribbon(start,Point(side*(profile[0]+gap+sway),sign*mix(390.0,310.0,open)),
                    Point(side*(profile[1]+gap-sway),sign*mix(390.0,180.0,open)),end,j%2,flow,(if(j==0)2.4 else .9)+f.bass*.8))
            }
        }
        val layers=edges.mapIndexed{i,base->
            val edge=base.copy(y=base.y+(if(base.y<0)-1 else 1)*((1-enter)+retract)*170,h=base.h*(1+.08*f.bass))
            val p=pose(layouts[f.previousStyle][i],i,f);val q=pose(layouts[f.style][i],i,f)
            val delay=i%5*.025;val local=ease((f.phase-delay)/(1-delay))
            val target=blend(p,q,local);val travel=sin(PI*local)
            val direction=if(i%2==0)-1 else 1
            target.x+=direction*travel*(8+i%4*3);target.h*=1+(.15+.15*f.drive+.18*f.impact)*travel
            val u=ease((open-delay)/(1-delay))
            val shape=blend(edge,target,u);val arc=sin(PI*u).pow(2)
            shape.x+=direction*arc*(8+i%4*3);shape.h*=1+arc*.25;shape.w/=sqrt(1+arc*.25)
            shape
        }.sortedBy{it.depth}
        return Scene(ribbons,layers,opacity,.65+f.percussion*1.5)
    }
    fun vertices(a:Shape,scale:Double=1.0,z:Double=0.0):List<Point>{
        val w=a.w/2;val h=a.h/2;val m=a.diamond
        val cos=cos(a.tilt);val sin=sin(a.tilt)
        return listOf(Point(mix(-w,0.0,m),-h),Point(w,mix(-h,0.0,m)),Point(mix(w,0.0,m),h),Point(-w,mix(h,0.0,m))).map { p->
            val x=p.x*scale;val y=p.y*scale;val xx=x*cos+z*sin;val zz=-x*sin+z*cos
            val f=540/max(160.0,540-a.depth-zz);Point(180+(a.x+xx)*f,390+(a.y+y)*f)
        }
    }
}
