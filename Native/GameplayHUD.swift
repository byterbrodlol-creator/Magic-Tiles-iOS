import SwiftUI
import UIKit
import QuartzCore
import AVFoundation
import UniformTypeIdentifiers
import Combine
import CryptoKit

// Wrong taps remain marked on the frozen board until the player retries or continues.
struct MissTapMarker: View {
    let touch: CGPoint
    let boardSize: CGSize
    var body: some View {
        let side = boardSize.width/4
        let x = min(boardSize.width-side/2,max(side/2,touch.x*boardSize.width))
        let y = min(boardSize.height-side/2,max(side/2,touch.y*boardSize.height))
        let red = Color(red:1,green:0.12,blue:0.22)
        ZStack {
            RoundedRectangle(cornerRadius:3)
                .fill(LinearGradient(colors:[red,Color(red:0.72,green:0.01,blue:0.12)],startPoint:.topLeading,endPoint:.bottomTrailing))
            RoundedRectangle(cornerRadius:3).strokeBorder(.white.opacity(0.9),lineWidth:2)
            Image(systemName:"xmark").font(.system(size:side*0.32,weight:.heavy)).foregroundStyle(.white)
        }.frame(width:side,height:side)
            .shadow(color:red.opacity(0.9),radius:12)
            .position(x:x,y:y)
    }
}

struct MedalCelebration: View {
    let index: Int
    let age: Double
    var body: some View {
        let major = index == 3 || index == 6
        let fade = min(1,max(0,(1.65-age)*3))
        let count = major ? 3 : 1
        ZStack {
            Canvas { ctx,size in
                let center = CGPoint(x:size.width/2,y:size.height/2)
                for i in 0..<(major ? 32 : 14) {
                    let a = Double(i)*2.39996
                    let distance = CGFloat(24+age*Double(48+i%5*20))
                    let x = center.x+CGFloat(cos(a))*distance
                    let y = center.y+CGFloat(sin(a))*distance+CGFloat(32*age*age)
                    let r = CGFloat(3+i%4)
                    var p = Path()
                    p.move(to:CGPoint(x:x,y:y-r))
                    p.addLine(to:CGPoint(x:x+r,y:y))
                    p.addLine(to:CGPoint(x:x,y:y+r))
                    p.addLine(to:CGPoint(x:x-r,y:y))
                    p.closeSubpath()
                    ctx.fill(p,with:.color((i%3==0 ? Color.white:Color.yellow).opacity(fade*0.85)))
                }
            }
            VStack(spacing:6) {
                HStack(spacing:5) {
                    ForEach(0..<count,id:\.self) { i in
                        MedalMark(crown:index>3,earned:true,size:major ? 42:35)
                            .shadow(color:.white,radius:2).shadow(color:.yellow,radius:9)
                            .rotationEffect(.degrees(Double(i-(count-1)/2)*12))
                    }
                }
                Text(index == 3 ? L10n.text("UNBELIEVABLE") : index == 6 ? L10n.text("ENDLESS MODE") : index<=3 ? L10n.text("STAR EARNED") : L10n.text("CROWN EARNED"))
                    .font(L10n.font("AvenirNext-HeavyItalic", size: major ? 29:21))
                    .foregroundStyle(LinearGradient(colors:[.white,.yellow,.orange],startPoint:.top,endPoint:.bottom))
                    .shadow(color:.purple,radius:3,x:1,y:3)
            }
        }.frame(width:330,height:145)
            .scaleEffect(1+0.32*exp(-age*6)*cos(age*14))
            .opacity(fade)
    }
}

struct ShieldBanner: View {
    let remaining: Double
    var body: some View {
        VStack(spacing:4) {
            Label(String(format:"SHIELD %.1fs",remaining),systemImage:"shield.fill")
                .font(.system(size:12,weight:.heavy,design:.rounded)).monospacedDigit()
                .foregroundStyle(.white)
            GeometryReader { geo in
                Capsule().fill(.white.opacity(0.22))
                    .overlay(alignment:.leading) {
                        Capsule().fill(LinearGradient(colors:[.white,ThemeStyle.current.accent],startPoint:.leading,endPoint:.trailing))
                            .frame(width:geo.size.width*CGFloat(remaining/ShieldRules.duration))
                    }
            }.frame(width:112,height:4)
        }.padding(9).background(ThemeStyle.current.accentDeep.opacity(0.75),in:RoundedRectangle(cornerRadius:12))
            .shadow(color:ThemeStyle.current.accent.opacity(0.8),radius:7)
    }
}

struct ScoreHUD: View {
    @AppStorage("MagicTiles.ShowTiming") private var showTiming = true
    let score: Int
    let best: Int
    let chain: Int
    let effect: HitEffect?
    let clock: Double
    let rate: Double
    var body: some View {
        let age = effect.map { max(0,(clock-$0.time)/max(0.01,rate)) } ?? 10
        let live = age < 0.75
        let pulse = live ? exp(-age*10) : 0
        let perfect = effect?.perfect == true
        let tint=ThemeStyle.judgment(effect?.label ?? "")
        ZStack(alignment:.top) {
            // Small, single-canvas impact flourish directly behind the judgment.
            Canvas { ctx,size in
                guard live,GamePreferences.particles>0 else { return }
                let fade = max(0,1-age/0.75)
                let center = CGPoint(x:size.width/2,y:88)
                let radius = CGFloat(52+age*95)
                let glow = CGRect(x:center.x-radius,y:center.y-radius,width:radius*2,height:radius*2)
                ctx.fill(Path(ellipseIn:glow),with:.radialGradient(Gradient(colors:[.white.opacity(fade*0.52),tint.opacity(fade*0.22),.clear]),center:center,startRadius:0,endRadius:radius))
                for i in 0..<Int(Double(perfect ? 14 : 8)*GamePreferences.particles) {
                    let angle = Double(i)*Double.pi/6+0.24
                    let distance = CGFloat(28+age*110)
                    let x = center.x+CGFloat(cos(angle))*distance
                    let y = center.y+CGFloat(sin(angle))*distance*0.55
                    let r = CGFloat(3+Double(i%3)*1.8)*CGFloat(fade)
                    var shard=Path()
                    let kind=i%5
                    let shapeTint=ThemeStyle.judgment(effect?.label ?? "")
                    switch kind{
                    case 0:
                        // Four-point sparkle.
                        for j in 0..<8{
                            let a=Double(j)*Double.pi/4
                            let d=j%2==0 ? r*1.6:r*0.35
                            let point=CGPoint(x:x+CGFloat(cos(a))*d,y:y+CGFloat(sin(a))*d)
                            if j==0{shard.move(to:point)}else{shard.addLine(to:point)}
                        }
                        shard.closeSubpath()
                    case 1:
                        shard.addEllipse(in:CGRect(x:x-r*0.65,y:y-r*0.65,width:r*1.3,height:r*1.3))
                    case 2:
                        shard.move(to:CGPoint(x:x,y:y-r*1.7));shard.addLine(to:CGPoint(x:x+r,y:y));shard.addLine(to:CGPoint(x:x,y:y+r*1.7));shard.addLine(to:CGPoint(x:x-r,y:y));shard.closeSubpath()
                    case 3:
                        shard.move(to:CGPoint(x:x-r,y:y+r));shard.addLine(to:CGPoint(x:x,y:y-r*1.5));shard.addLine(to:CGPoint(x:x+r,y:y+r));shard.closeSubpath()
                    default:
                        shard.addRoundedRect(in:CGRect(x:x-r*0.45,y:y-r,width:r*0.9,height:r*2),cornerSize:CGSize(width:r*0.25,height:r*0.25))
                    }
                    if kind==1 || kind==3{ctx.stroke(shard,with:.color(shapeTint.opacity(fade*0.9)),lineWidth:1.1)}
                    else{ctx.fill(shard,with:.color(shapeTint.opacity(fade*0.72)));if perfect{ctx.stroke(shard,with:.color(.white.opacity(fade*0.7)),lineWidth:0.7)}}
                }
                let streak = CGRect(x:center.x-108,y:center.y+12,width:216,height:4)
                ctx.fill(Path(streak),with:.linearGradient(Gradient(colors:[.clear,tint.opacity(fade),.white.opacity(fade),tint.opacity(fade),.clear]),startPoint:CGPoint(x:streak.minX,y:streak.midY),endPoint:CGPoint(x:streak.maxX,y:streak.midY)))
            }.frame(height:150).allowsHitTesting(false)
            VStack(spacing:0) {
                GameScoreReveal(score:score)
                    .foregroundStyle(.white)
                    .shadow(color:.black.opacity(0.25),radius:3,x:0,y:3)
                    .shadow(color:tint.opacity(pulse*0.85),radius:12)
                ZStack {
                    if live, let effect = effect {
                        JudgmentBanner(label:effect.label,perfect:effect.perfect,age:age)
                        if effect.points > 0 && GamePreferences.floatingPoints {
                            Text("+\(effect.points)").font(L10n.font("AvenirNext-HeavyItalic", size: 19))
                                .foregroundStyle(.white)
                                .shadow(color:tint,radius:5)
                                .offset(x:115,y:CGFloat(-15-age*38))
                                .opacity(max(0,1-age/0.75))
                        }
                    }
                }.frame(height:44)
                if showTiming,live,let ms=effect?.timingMS {
                    let label=TimingRules.label(ms)
                    Text(L10n.format("%@ · %@", L10n.text(label), L10n.format("%+.0f ms", ms)))
                        .font(.system(size:11,weight:.heavy,design:.monospaced))
                        .foregroundStyle(label=="ON BEAT" ? ThemeStyle.complete : label=="EARLY" ? ThemeStyle.current.accent : ThemeStyle.warning)
                        .padding(.horizontal,8).padding(.vertical,3)
                        .background(.black.opacity(0.48),in:Capsule())
                        .opacity(min(1,max(0,(0.75-age)*6)))
                }
                if chain > 1 {
                    HStack(spacing:4) {
                        Image(systemName:"bolt.fill").foregroundStyle(ThemeStyle.medal)
                        Text("×\(chain)").monospacedDigit()
                        Text("COMBO").font(.system(size:9,weight:.heavy)).tracking(1)
                    }.font(L10n.font("AvenirNext-HeavyItalic", size: 17))
                        .foregroundStyle(.white).padding(.horizontal,10).padding(.vertical,4)
                        .background(.black.opacity(0.15),in:Capsule())
                        .shadow(color:tint.opacity(pulse),radius:7)
                }
            }
        }.frame(height:showTiming ? 169:147)
    }
}

struct JudgmentBanner: View {
    let label: String
    let perfect: Bool
    let age: Double
    var body: some View {
        let fade = min(1,max(0,(0.75-age)*6))
        let punch = 1+0.32*exp(-age*11)*cos(age*24)
        let colors=ThemeStyle.judgmentGradient(label)
        ZStack {
            Text(L10n.text(label)).font(L10n.font("AvenirNext-HeavyItalic", size: 35)).tracking(0.6)
                .foregroundStyle(ThemeStyle.current.accentDeep.opacity(0.6)).offset(x:2,y:4)
            Text(L10n.text(label)).font(L10n.font("AvenirNext-HeavyItalic", size: 35)).tracking(0.6)
                .foregroundStyle(LinearGradient(colors:colors,startPoint:.topLeading,endPoint:.bottomTrailing))
                .shadow(color:.white,radius:0,x:1,y:0)
                .shadow(color:.white,radius:0,x:-1,y:0)
                .shadow(color:.white,radius:0,x:0,y:1)
                .shadow(color:.white,radius:0,x:0,y:-1)
                .shadow(color:colors[1].opacity(0.8),radius:8)
            Image(systemName:"sparkle").font(.system(size:16,weight:.heavy)).foregroundStyle(.white)
                .offset(x:-82-CGFloat(age*20),y:-13).opacity(fade)
            Image(systemName:"sparkle").font(.system(size:12,weight:.heavy)).foregroundStyle(.white)
                .offset(x:86+CGFloat(age*20),y:11).opacity(fade)
        }.scaleEffect(punch).offset(y:CGFloat(-age*8)).opacity(fade)
    }
}
