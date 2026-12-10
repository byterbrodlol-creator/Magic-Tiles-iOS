import SwiftUI
import UIKit
import AVFoundation
import UniformTypeIdentifiers
import Charts

struct ResultsDetail:View {
    let record:PlayRecord
    var body:some View {
        VStack(spacing:8) {
            if SpectrumStyle.enabled{
                VStack(alignment:.leading,spacing:6){
                    Text(L10n.text("SESSION / ")+L10n.text(record.mode).uppercased()).font(.caption2.weight(.heavy)).tracking(1).foregroundStyle(.secondary)
                    Text(record.title.uppercased()).font(L10n.font("AvenirNext-Heavy", size: 22)).italic().lineLimit(2)
                    Text((record.engine.flatMap{ChartEngine(rawValue:$0)}?.title ?? L10n.text("LEGACY")).uppercased()+(record.custom ? L10n.text(" / CUSTOM"):""))
                        .font(.caption2.weight(.heavy)).tracking(0.7).foregroundStyle(SpectrumStyle.accent(ThemeStyle.accent(GamePreferences.theme)))
                }.frame(maxWidth:.infinity,alignment:.leading)
            }else{
                Text(record.title).font(.headline).lineLimit(2).multilineTextAlignment(.center)
                Text(L10n.text(record.mode).uppercased()+" · "+(record.engine.flatMap{ChartEngine(rawValue:$0)}?.title ?? L10n.text("LEGACY"))+(record.custom ? L10n.text(" · CUSTOM"):"")).font(.caption.bold()).foregroundStyle(ThemeStyle.accent(GamePreferences.theme)).padding(.horizontal,12).padding(.vertical,5).background(ThemeStyle.accent(GamePreferences.theme).opacity(0.15),in:RoundedRectangle(cornerRadius:6))
            }
            if SpectrumStyle.enabled{
                VStack(alignment:.leading,spacing:5){
                    Text("FINAL SCORE").font(.caption2.bold()).tracking(1).foregroundStyle(Color(white:0.27))
                    RollingNumber(value:record.score,size:48,grouped:true,animateEntry:true).italic().foregroundStyle(Color.black)
                    Text(String(format:"%.1f%% ACCURACY",record.accuracy)).font(.subheadline.bold()).foregroundStyle(Color.black)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(12)
                    .background(SpectrumSlant(left:0,right:0.10).fill(Color(red:0.941,green:0.937,blue:0.906)))
            }else{
                RollingNumber(value:record.score,size:36,grouped:true,animateEntry:true).foregroundStyle(ThemeStyle.medal)
                Text(String(format:"%.1f%% ACCURACY",record.accuracy)).font(.headline).foregroundStyle(ThemeStyle.complete)
            }
            HStack { ForEach(0..<6){i in MedalMark(crown:i>=3,earned:i<3 ? i<record.stars:i-3<record.crowns)} }
            HStack { metric("PERFECT",record.perfect,ThemeStyle.perfect);metricDivider;metric("GREAT",record.great,ThemeStyle.great);metricDivider;metric("COOL",record.cool,ThemeStyle.cool) }
            Divider()
            HStack { metric("MISS",record.totalMisses,ThemeStyle.miss);metricDivider;metric("SKIPPED",record.skipped,ThemeStyle.warning);metricDivider;metric("MAX COMBO",record.maxCombo,.white) }
            Divider()
            Text(L10n.format("%.2f× max speed · %.0f s", record.maxRate,record.seconds)).font(.caption)
            if record.timingCount>0 { Text(L10n.format("Mean timing %+.0f ms", record.timingSum/Double(record.timingCount))).font(.caption).foregroundStyle(.secondary) }
        }.padding(16)
    }
    var metricDivider:some View{Rectangle().fill(.white.opacity(0.13)).frame(width:1,height:35)}
    func metric(_ label:String,_ value:Int,_ color:Color)->some View {
        VStack{Text("\(value)").font(.headline.monospacedDigit());Text(L10n.text(label)).font(.system(size:9,weight:.bold)).foregroundStyle(color)}.frame(maxWidth:.infinity)
    }
}
struct StatsScreen:View {
    @ObservedObject var game:Game
    @Environment(\.dismiss) var dismiss
    private var ink:Color{SpectrumStyle.accent(ThemeStyle.current.accent)}
    @ViewBuilder var body:some View {
        if SpectrumStyle.enabled{
            NavigationStack{
                VStack(spacing:0){
                    SpectrumPageHeader(title:"STATISTICS",accent:ink,back:{dismiss()})
                    spectrumContent
                }.background(SpectrumStyle.base.ignoresSafeArea())
                    .toolbar(.hidden,for:.navigationBar)
            }.tint(ink)
        }else{
            NavigationStack{
                statisticsContent.background(ThemeStyle.current.screen.ignoresSafeArea())
                    .navigationTitle("Statistics").navigationBarTitleDisplayMode(.large)
                    .toolbar{ToolbarItem(placement:.confirmationAction){Button("Done"){dismiss()}.font(.subheadline.bold())}}
            }.tint(ThemeStyle.accent(GamePreferences.theme))
        }
    }
    private var spectrumContent:some View{
        ScrollView{
            LazyVStack(alignment:.leading,spacing:14){
                let records=game.history
                SpectrumStatsStrip(values:[("SESSIONS",String(records.count)),("SONGS CLEARED",String(game.library.filter{$0.completions>0}.count)),("HOURS",String(format:"%.1f",records.reduce(0){$0+$1.seconds}/3600))])
                if records.isEmpty{
                    VStack(alignment:.leading,spacing:6){
                        Text("NO SESSIONS YET").font(.headline.weight(.heavy)).italic()
                        Text("Play a song to collect statistics.").font(.caption).foregroundStyle(.secondary)
                    }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(SpectrumStyle.surface)
                }else{
                    spectrumAccuracy(Array(records.prefix(30)).reversed().map{$0})
                    spectrumJudgments(records)
                    HStack{
                        Text("SESSION HISTORY").font(.headline.weight(.heavy)).italic()
                        Spacer(minLength:4)
                        Text(L10n.text("LAST ")+String(min(records.count,50))).font(.caption2.weight(.heavy)).foregroundStyle(.secondary)
                    }.padding(.top,3)
                    ForEach(records.prefix(50)){rec in
                        spectrumHistoryRow(rec)
                        Rectangle().fill(Color.white.opacity(0.10)).frame(height:1)
                    }
                }
            }.padding(.horizontal,16).padding(.bottom,16).padding(.top,8)
                .frame(maxWidth:580).frame(maxWidth:.infinity)
        }.clipped()
    }
    private func spectrumAccuracy(_ records:[PlayRecord])->some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                Text("RECENT ACCURACY").font(.headline.weight(.heavy)).italic()
                Spacer(minLength:4)
                Text(L10n.text("LAST ")+String(records.count)).font(.caption2.weight(.heavy)).foregroundStyle(.secondary)
            }
            Chart(records){rec in
                LineMark(x:.value("Date",rec.date),y:.value("Accuracy",rec.accuracy))
                    .foregroundStyle(ink).lineStyle(StrokeStyle(lineWidth:2,lineCap:.square))
                PointMark(x:.value("Date",rec.date),y:.value("Accuracy",rec.accuracy))
                    .foregroundStyle(ink).symbolSize(16)
            }.chartYScale(domain:0...100)
                .chartYAxis{
                    AxisMarks(position:.trailing,values:[0,25,50,75,100]){
                        AxisGridLine(stroke:StrokeStyle(lineWidth:0.5)).foregroundStyle(Color.white.opacity(0.13))
                        AxisValueLabel().font(.caption2)
                    }
                }
                .chartXAxis{
                    AxisMarks(values:.automatic(desiredCount:4)){
                        AxisGridLine(stroke:StrokeStyle(lineWidth:0.5,dash:[2,3])).foregroundStyle(Color.white.opacity(0.10))
                        AxisValueLabel().font(.caption2)
                    }
                }
                .frame(height:150).padding(10).background(SpectrumStyle.surface)
        }
    }
    private func spectrumJudgments(_ records:[PlayRecord])->some View{
        let totals=[("PERFECT",records.reduce(0){$0+$1.perfect},ThemeStyle.perfect),
                    ("GREAT",records.reduce(0){$0+$1.great},ThemeStyle.great),
                    ("COOL",records.reduce(0){$0+$1.cool},ThemeStyle.cool),
                    ("MISS",records.reduce(0){$0+$1.totalMisses},ThemeStyle.miss)]
        let peak=max(1,totals.map{$0.1}.max() ?? 1)
        return VStack(alignment:.leading,spacing:10){
            Text("JUDGMENTS").font(.headline.weight(.heavy)).italic()
            VStack(spacing:9){
                ForEach(totals.indices,id:\.self){i in
                    HStack(spacing:8){
                        Text(L10n.text(totals[i].0)).font(.caption2.weight(.heavy)).foregroundStyle(totals[i].2).frame(width:58,alignment:.leading)
                        GeometryReader{geo in
                            ZStack(alignment:.leading){
                                Rectangle().fill(SpectrumStyle.base)
                                Rectangle().fill(totals[i].2)
                                    .frame(width:geo.size.width*CGFloat(Double(totals[i].1)/Double(peak)))
                            }
                        }.frame(height:7)
                        Text(totals[i].1.formatted(.number.locale(L10n.locale))).font(.caption.weight(.bold)).monospacedDigit()
                            .frame(minWidth:62,alignment:.trailing)
                    }.accessibilityElement(children:.combine)
                }
            }.padding(12).background(SpectrumStyle.surface)
        }
    }
    private func spectrumHistoryRow(_ rec:PlayRecord)->some View{
        let track=game.library.first(where:{$0.fingerprint==rec.fingerprint})
        return NavigationLink{
            SpectrumHistoryResult(game:game,record:rec,track:track,accent:ink)
        }label:{
            HStack(spacing:10){
                if let track{SongArtwork(track:track,size:46,cornerRadius:0)}
                else{Rectangle().fill(SpectrumStyle.surface).frame(width:46,height:46).overlay{SpectrumIcon(symbol:"music.note.list",size:20).foregroundStyle(ink)}}
                VStack(alignment:.leading,spacing:4){
                    Text(track?.displayTitle ?? rec.title).font(.subheadline.weight(.heavy)).foregroundStyle(.white).lineLimit(1)
                    Text(rec.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: L10n.locale))).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth:.infinity,alignment:.leading)
                VStack(alignment:.trailing,spacing:4){
                    Text(rec.score.formatted(.number.locale(L10n.locale))).font(.system(size:20,weight:.heavy)).italic().monospacedDigit().foregroundStyle(.white)
                    Text(String(format:"%.1f%%",rec.accuracy)).font(.caption.weight(.bold)).monospacedDigit().foregroundStyle(ink)
                }
                SpectrumIcon(symbol:"chevron.right",size:13).foregroundStyle(ink)
            }.padding(.vertical,4).frame(minHeight:56).contentShape(Rectangle())
        }.buttonStyle(MenuMotionButtonStyle())
    }
    private var statisticsContent:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:16){
                    let records=game.history
                    if SpectrumStyle.enabled{
                        SpectrumStatsStrip(values:[("SESSIONS",String(records.count)),("SONGS CLEARED",String(game.library.filter{$0.completions>0}.count)),("HOURS",String(format:"%.1f",records.reduce(0){$0+$1.seconds}/3600))])
                    }else{
                    HStack(spacing:8){
                        summary(String(records.count),"sessions")
                        divider
                        summary(String(game.library.filter{$0.completions>0}.count),"songs cleared")
                        divider
                        summary(String(format:"%.1f h",records.reduce(0){$0+$1.seconds}/3600),"hours played")
                    }.padding(.vertical,16).padding(.horizontal,6).referenceCard()
                    }
                    if records.isEmpty { Text("Play a song to collect statistics.").foregroundStyle(.secondary) }
                    else {
                        Text(SpectrumStyle.enabled ? L10n.text("RECENT ACCURACY"):L10n.text("Recent accuracy")).font(.title3.weight(.heavy)).modifier(SpectrumConditionalItalic(enabled:SpectrumStyle.enabled))
                        Chart(Array(records.prefix(30)).reversed()) { rec in
                            LineMark(x:.value("Date",rec.date),y:.value("Accuracy",rec.accuracy)).foregroundStyle(SpectrumStyle.enabled ? ink:Color.white)
                            PointMark(x:.value("Date",rec.date),y:.value("Accuracy",rec.accuracy)).foregroundStyle(SpectrumStyle.enabled ? ink:Color.white)
                        }.chartYScale(domain:0...100).frame(height:150).padding(14).modifier(SpectrumPanelStyle())
                        Text(SpectrumStyle.enabled ? L10n.text("JUDGMENTS"):L10n.text("Judgments")).font(.title3.weight(.heavy)).modifier(SpectrumConditionalItalic(enabled:SpectrumStyle.enabled))
                        let totals=[("Perfect",records.reduce(0){$0+$1.perfect}),("Great",records.reduce(0){$0+$1.great}),("Cool",records.reduce(0){$0+$1.cool}),("Miss",records.reduce(0){$0+$1.totalMisses})]
                        Chart {
                            ForEach(totals.indices,id:\.self){i in
                                BarMark(x:.value("Rating",totals[i].0),y:.value("Count",totals[i].1)).foregroundStyle(by:.value("Rating",totals[i].0))
                            }
                        }.chartForegroundStyleScale(["Perfect":ThemeStyle.perfect,"Great":ThemeStyle.great,"Cool":ThemeStyle.cool,"Miss":ThemeStyle.miss])
                            .chartLegend(position:.bottom,alignment:.leading)
                            .frame(height:170).padding(14).modifier(SpectrumPanelStyle())
                        if SpectrumStyle.enabled{Text("SESSION HISTORY").font(.title3.weight(.heavy)).italic()}
                        VStack(spacing:8){
                            ForEach(records.prefix(50)){rec in
                                let track=game.library.first(where:{$0.fingerprint==rec.fingerprint})
                                NavigationLink{
                                    if SpectrumStyle.enabled{SpectrumHistoryResult(game:game,record:rec,track:track,accent:ink)}
                                    else{ScrollView{
                                        VStack{ResultsDetail(record:rec).referenceCard();if let track=track{NavigationLink("Song information and statistics"){TrackResultsScreen(game:game,trackID:track.id)}}}.padding()
                                    }.navigationTitle("Results")}
                                }label:{
                                    HStack(spacing:12){
                                        if let track=track{SongArtwork(track:track,size:50,cornerRadius:SpectrumStyle.enabled ? 0:9)}
                                        else{RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:9).fill(.white.opacity(0.08)).frame(width:50,height:50).overlay{Image(systemName:"music.note").foregroundStyle(.secondary)}}
                                        VStack(alignment:.leading,spacing:4){
                                            Text(track?.displayTitle ?? rec.title).font(.subheadline.bold()).lineLimit(2).foregroundStyle(.white)
                                            Text(rec.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: L10n.locale))).font(.caption2).foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength:3)
                                        Text(String(format:"%.1f%%",rec.accuracy)).font(.subheadline.bold()).monospacedDigit().foregroundStyle(ThemeStyle.accent(GamePreferences.theme))
                                        Rectangle().fill(.white.opacity(0.15)).frame(width:1,height:25)
                                        Text(rec.score.formatted(.number.locale(L10n.locale))).font(.subheadline.bold()).monospacedDigit().foregroundStyle(ThemeStyle.medal)
                                    }.padding(10).modifier(SpectrumPanelStyle())
                                }.buttonStyle(MenuMotionButtonStyle())
                            }
                        }.padding(.top,3)
                    }
                }.padding(16)
        }.clipped()
    }
    var divider:some View{Rectangle().fill(.white.opacity(0.16)).frame(width:1,height:35)}
    func summary(_ value:String,_ label:String)->some View{
        VStack(spacing:5){Text(value).font(.title2.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75);Text(L10n.text(label)).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)}.frame(maxWidth:.infinity)
    }
}
private struct SpectrumHistoryResult:View{
    @ObservedObject var game:Game
    let record:PlayRecord
    let track:SavedTrack?
    let accent:Color
    @Environment(\.dismiss) private var dismiss
    var body:some View{
        VStack(spacing:0){
            SpectrumPageHeader(title:"RESULTS",accent:accent,back:{dismiss()})
            ScrollView{
                VStack(spacing:12){
                    ResultsDetail(record:record).padding(12).background(SpectrumStyle.surface)
                    if let track{
                        NavigationLink{TrackResultsScreen(game:game,trackID:track.id)}label:{
                            SpectrumActionLabel(title:"Song information and statistics",icon:"chart.bar",accent:accent)
                        }.buttonStyle(MenuMotionButtonStyle())
                    }
                }.padding(16)
            }
        }.background(SpectrumStyle.base.ignoresSafeArea()).toolbar(.hidden,for:.navigationBar)
    }
}
