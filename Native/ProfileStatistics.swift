import SwiftUI

// Own-profile counters use the transition phase directly. Other screens
// retain their original RollingNumber behavior.
private struct ProfileRollingValue:View{
    let value:Int
    var grouped=false
    let delay:Double
    private var size:CGFloat{SpectrumStyle.enabled ? 25:17}
    @Environment(\.profileSharedProgress) private var progress
    var body:some View{
        if let progress{
            ProfileRollingFrame(value:value,grouped:grouped,delay:delay,progress:progress,size:size)
        }else{
            RollingNumber(value:value,size:size,grouped:grouped,animateEntry:true)
        }
    }
}
private struct ProfileRollingFrame:View,Animatable{
    let value:Int
    let grouped:Bool
    let delay:Double
    var progress:Double
    var size:CGFloat=17
    var animatableData:Double{get{progress}set{progress=newValue}}
    var body:some View{
            let digits=Array(String(max(0,value)).reversed()).compactMap{$0.wholeNumberValue}
            HStack(spacing:0){
                ForEach(Array(digits.indices.reversed()),id:\.self){i in
                    let start=delay+0.07+Double(min(5,i))*0.018
                    let t=ProfileMotion.portal((progress-start)/max(0.01,min(0.43,1-start)))
                    RollingDigit(position:Double(digits[i])*t,size:size)
                    if grouped && i>0 && i%3==0{Text(",").font(.system(size:size,weight:.heavy,design:.rounded))}
                }
            }.fixedSize(horizontal:true,vertical:false)
             .transaction{$0.animation=nil}
    }
}
struct ProfileSummary:View {
    let stats:AccountStats
    let accent:Color
    private var time:String{
        stats.seconds>=3600 ? String(format:"%.1f h",Double(stats.seconds)/3600):"\(stats.seconds/60) min"
    }
    private var editorial:Bool{SpectrumStyle.enabled}
    var body:some View {
        VStack(spacing:10){
            if let xp=stats.xp{ProfileLevelCard(xp:xp,today:stats.xpToday,accent:accent)}
            let layout:AnyLayout=editorial ? AnyLayout(VStackLayout(spacing:0)):AnyLayout(HStackLayout(spacing:8))
            layout{
            cell("clock",time,"Play time",delay:0.23,x:-28,y:0){
                HStack(spacing:1){
                    if stats.seconds>=3600{
                        let tenths=Int((Double(stats.seconds)/360).rounded())
                        ProfileRollingValue(value:tenths/10,delay:0.23)
                        Text(".").font(.system(size:editorial ? 25:17,weight:.heavy,design:.rounded))
                        ProfileRollingValue(value:tenths%10,delay:0.23)
                        Text(" h").font(.system(size:editorial ? 17:14,weight:.bold))
                    }else{
                        ProfileRollingValue(value:max(0,stats.seconds/60),delay:0.23)
                        Text(" min").font(.system(size:editorial ? 17:14,weight:.bold))
                    }
                }
            }
            cell("music.note",stats.played.formatted(.number.locale(L10n.locale)),"Played",delay:0.29,x:0,y:24){
                ProfileRollingValue(value:stats.played,grouped:true,delay:0.29)
            }
            cell("trophy",stats.wins.formatted(.number.locale(L10n.locale)),"Online wins",delay:0.35,x:28,y:0){
                ProfileRollingValue(value:stats.wins,grouped:true,delay:0.35)
            }
            }.padding(.horizontal,editorial ? 12:0).padding(.vertical,editorial ? 6:0)
                .background(editorial ? Color(red:0.941,green:0.937,blue:0.906):Color.clear)
        }
    }
    @ViewBuilder private func cell<Value:View>(_ icon:String,_ value:String,_ title:String,delay:Double,x:CGFloat,y:CGFloat,@ViewBuilder number:()->Value)->some View {
        if editorial{
            let dark=Color(red:0.067,green:0.075,blue:0.063)
            HStack(spacing:12){
                SpectrumIcon(symbol:icon,size:19).foregroundStyle(dark).frame(width:22)
                Text(title.uppercased()).font(.caption.weight(.semibold))
                    .foregroundStyle(Color(red:0.27,green:0.29,blue:0.25)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength:4)
                ViewThatFits(in:.horizontal){
                    number()
                    Text(value).font(.system(size:25,weight:.heavy)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                }.foregroundStyle(dark)
            }.frame(minHeight:55)
                .overlay(alignment:.bottom){
                    if icon != "trophy"{Rectangle().fill(dark.opacity(0.13)).frame(height:1)}
                }
                .accessibilityElement(children:.ignore).accessibilityLabel(L10n.text(title)+": "+value)
                .modifier(ProfileArrival(delay:delay,x:16,y:0))
        }else{
        VStack(spacing:7){
            Image(systemName:icon).font(.headline).foregroundStyle(accent)
            ViewThatFits(in:.horizontal){
                number()
                Text(value).font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            }
            Text(L10n.text(title)).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
        }.padding(.vertical,14).frame(maxWidth:.infinity)
         .background(Color.black.opacity(0.32),in:RoundedRectangle(cornerRadius:13))
         .overlay{RoundedRectangle(cornerRadius:13).strokeBorder(.white.opacity(0.10))}
         .accessibilityElement(children:.ignore).accessibilityLabel(L10n.text(title)+": "+value)
         .modifier(ProfileArrival(delay:delay,x:x,y:y))
        }
    }
}


struct ProfileLevelCard:View {
    let xp:Int
    let today:Int?
    let accent:Color
    @Environment(\.profileSharedProgress) private var sharedProgress
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var entered=false
    private var displayedFraction:Double{
        guard SpectrumStyle.enabled && !reduced else{return fraction}
        if let sharedProgress{return fraction*ProfileMotion.ease(max(0,min(1,(sharedProgress-0.16)/0.70)))}
        return entered ? fraction:0
    }
    private var level:Int{PlayerLevel.level(xp)}
    private var start:Int{PlayerLevel.threshold(level)}
    private var end:Int{PlayerLevel.threshold(min(100,level+1))}
    private var fraction:Double{level>=100 ? 1:min(1,max(0,Double(xp-start)/Double(max(1,end-start))))}
    var body:some View {
        VStack(alignment:.leading,spacing:9){
            HStack{
                if SpectrumStyle.enabled{
                    Text("LEVEL "+String(format:"%02d",level)).font(L10n.font("AvenirNext-Heavy", size: 22)).italic()
                        .foregroundStyle(SpectrumStyle.accent(accent))
                }else{Label("LEVEL \(level)",systemImage:"bolt.fill").font(.headline.weight(.heavy)).foregroundStyle(accent)}
                Spacer()
                Text(L10n.format("%@ XP", xp.formatted(.number.locale(L10n.locale)))).font(.subheadline.bold().monospacedDigit())
            }
            GeometryReader{geo in
                ZStack(alignment:.leading){
                    if SpectrumStyle.enabled{
                        Rectangle().fill(SpectrumStyle.base)
                        SpectrumSlant(left:0,right:0.12).fill(SpectrumStyle.accent(accent))
                            .frame(width:geo.size.width*CGFloat(displayedFraction))
                    }else{
                        Capsule().fill(Color.white.opacity(0.12))
                        Capsule().fill(LinearGradient(colors:[accent.opacity(0.55),accent],startPoint:.leading,endPoint:.trailing))
                            .frame(width:geo.size.width*CGFloat(fraction))
                    }
                }
            }.frame(height:SpectrumStyle.enabled ? 8:7)
            HStack{
                Text(level>=100 ? L10n.text("Maximum level"):L10n.format("%@ XP to level %lld", max(0,end-xp).formatted(.number.locale(L10n.locale)), Int64(level+1)))
                Spacer()
                if let today{Text(L10n.format("%lld/600 today", Int64(today)))}
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }.padding(14)
        .background(SpectrumStyle.enabled ? SpectrumStyle.surface:Color.black.opacity(0.32),in:RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:13))
        .overlay{if !SpectrumStyle.enabled{RoundedRectangle(cornerRadius:13).strokeBorder(.white.opacity(0.10))}}
        .modifier(ProfileArrival(delay:0.21,x:0,y:8))
        .onAppear{
            guard SpectrumStyle.enabled && sharedProgress == nil && !reduced else{entered=true;return}
            withAnimation(SpectrumStyle.motion(0.70)){entered=true}
        }
        .animation(SpectrumStyle.enabled && sharedProgress == nil && !reduced ? SpectrumStyle.motion(0.35):nil,value:fraction)
    }
}

struct ProfileRecords: View {
    let records: [AccountRecord]
    let titles: [String: String]
    let accent: Color
    let theme: String
    var body:some View{
        let best=Dictionary(grouping:records,by:{"\($0.fingerprint)|\($0.engine)|\($0.difficulty)|\($0.chartKey)"})
            .values.compactMap{$0.max(by:{$0.score<$1.score})}.sorted{$0.score>$1.score}
        return VStack(alignment:.leading,spacing:10){
            if !SpectrumStyle.enabled{Text("Records").font(.headline)}
            ForEach(best.prefix(15)){r in
                HStack{
                    VStack(alignment:.leading,spacing:2){
                        let title=titles[r.fingerprint]
                        Text(title ?? L10n.text("Track ")+String(r.fingerprint.prefix(6))).lineLimit(1)
                        Text(L10n.text(r.engine)+" · "+L10n.text(r.difficulty)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(r.score.formatted(.number.locale(L10n.locale))).font(.subheadline.bold().monospacedDigit()).foregroundStyle(accent)
                }
            }
        }.modifier(SpectrumProfileInnerCard(theme:theme))
    }
}
struct ProfileMatchHistory: View {
    let matches: [AccountMatch]
    let accent: Color
    let theme: String
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            if !SpectrumStyle.enabled{Text("Match history").font(.headline)}
            ForEach(matches.prefix(20)){m in
                HStack{
                    Text("#\(m.place)").font(.headline.monospacedDigit()).foregroundStyle(accent)
                    VStack(alignment:.leading,spacing:2){
                        Text(m.mode)
                        Text(L10n.text(m.difficulty)+" · "+Date(timeIntervalSince1970:m.playedMs/1000).formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: L10n.locale)))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(m.score.formatted(.number.locale(L10n.locale))).font(.subheadline.bold().monospacedDigit())
                }
            }
        }.modifier(SpectrumProfileInnerCard(theme:theme))
    }
}
