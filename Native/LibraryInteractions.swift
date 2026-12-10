import SwiftUI
import Charts

struct TrackResultsScreen:View {
    @ObservedObject var game:Game
    let trackID:UUID
    var onClose:(()->Void)?=nil
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var historyOpen=false
    @State private var selectedSession:PlayRecord?
    @State private var editingTrack: SavedTrack?
    @State private var speechLanguage = "Device"
    @State private var coverSource = "Auto"
    @State private var lyricSource = "Auto"
    private var spectrum:Bool{SpectrumStyle.enabled}
    private var statsAccent:Color{SpectrumStyle.accent(ThemeStyle.current.accent)}

    private func close(){if let onClose{onClose()}else{dismiss()}}
    private func pageMotion(_ action:()->Void){withAnimation(reduced ? nil:.linear(duration:0.58)){action()}}
    private func statsHeader(_ title:String,back:@escaping ()->Void)->some View{
        HStack(spacing:10){
            Button(action:back){SpectrumIcon(symbol:"chevron.left",size:20).frame(width:44,height:44).background(SpectrumStyle.surface)}
                .buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Back")
            VStack(alignment:.leading,spacing:4){
                Text("MAGIC TILES / SPECTRUM").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
                Text(L10n.text(title)).font(L10n.font("AvenirNext-Heavy", size: 26)).italic().lineLimit(2)
            }
            Spacer(minLength:0)
        }.foregroundStyle(.white)
    }
    private func statsBanner(_ track:SavedTrack)->some View{
        HStack(spacing:12){
            VStack(alignment:.leading,spacing:6){
                Text("TRACK").font(.caption2.bold()).tracking(1).foregroundStyle(statsAccent)
                Text(track.displayTitle.uppercased()).font(L10n.font("AvenirNext-Heavy", size: 23)).italic().lineLimit(3).minimumScaleFactor(0.7)
                Text(L10n.artist(track)+" · "+track.timeLabel).font(.caption).foregroundStyle(.white.opacity(0.8))
            }.frame(maxWidth:.infinity,alignment:.leading)
            SongArtwork(track:track,size:88,cornerRadius:0).padding(3).overlay{SpectrumCoverBorder(accent:statsAccent,radius:0)}
        }.padding(16).background{SpectrumBannerPaint(palette:ThemeStyle.current,number:"")}
    }
    private var trackRecords: [PlayRecord] {
        guard let fingerprint = game.library.first(where: { $0.id == trackID })?.fingerprint else { return [] }
        return game.history.filter { $0.fingerprint == fingerprint }
    }
    private func historyChart(_ records:[PlayRecord])->some View{
        Chart(Array(records.prefix(30)).reversed()){rec in
            LineMark(x:.value("Date",rec.date),y:.value("Accuracy",rec.accuracy)).foregroundStyle(statsAccent)
            PointMark(x:.value("Date",rec.date),y:.value("Accuracy",rec.accuracy)).foregroundStyle(statsAccent)
        }.chartYScale(domain:0...100).frame(height:170).padding(12).background(SpectrumStyle.surface)
    }
    private var historyPage:some View{
        let records = trackRecords
        return ScrollView{
            VStack(alignment:.leading,spacing:12){
                statsHeader("SESSION HISTORY"){pageMotion{historyOpen=false}}
                if let track=game.library.first(where:{$0.id==trackID}){statsBanner(track)}
                SpectrumStatsStrip(values:[("SESSIONS",String(records.count)),("MISSES",String(records.reduce(0){$0+$1.totalMisses}))])
                if records.count>1{Text("RECENT ACCURACY").font(.headline.weight(.heavy)).italic();historyChart(records)}
                Text("ALL SESSIONS").font(.headline.weight(.heavy)).italic()
                ForEach(records.prefix(50)){rec in
                    Button{pageMotion{selectedSession=rec}}label:{
                        HStack{
                            VStack(alignment:.leading,spacing:4){
                                Text(rec.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: L10n.locale))).font(.subheadline.bold()).foregroundStyle(.white)
                                Text(L10n.text(rec.mode)+" · "+(rec.engine.flatMap{ChartEngine(rawValue:$0)}?.title ?? "Legacy")).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength:4)
                            VStack(alignment:.trailing,spacing:3){
                                Text(rec.score.formatted(.number.locale(L10n.locale))).font(.headline.weight(.heavy)).italic().foregroundStyle(ThemeStyle.medal)
                                Text(String(format:"%.1f%%",rec.accuracy)).font(.caption).foregroundStyle(statsAccent)
                            }
                            SpectrumIcon(symbol:"chevron.right",size:16).foregroundStyle(.secondary)
                        }.padding(12).frame(minHeight:64).background(SpectrumStyle.surface)
                    }.buttonStyle(MenuMotionButtonStyle())
                }
                if records.isEmpty{Text("No sessions yet.").foregroundStyle(.secondary)}
            }.padding(16)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(SpectrumStyle.base.ignoresSafeArea())
    }
    private func sessionPage(_ rec:PlayRecord)->some View{
        ScrollView{
            VStack(alignment:.leading,spacing:12){
                statsHeader("SESSION RESULTS"){pageMotion{selectedSession=nil}}
                if let track=game.library.first(where:{$0.id==trackID}){statsBanner(track)}
                Text(rec.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: L10n.locale))).font(.caption).foregroundStyle(.secondary)
                ResultsDetail(record:rec).background(SpectrumStyle.surface)
            }.padding(16)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(SpectrumStyle.base.ignoresSafeArea())
    }
    private var trackResultsContent:some View {
        NavigationStack {
            VStack(spacing:0){
                if spectrum{
                    statsHeader("SONG STATISTICS",back:close)
                        .padding(.horizontal,20).padding(.vertical,10)
                        .frame(maxWidth:.infinity).background(SpectrumStyle.base)
                }
                ScrollView {
                if let track=game.library.first(where:{$0.id==trackID}){
                    VStack(alignment:.leading,spacing:18){
                        if spectrum{
                            statsBanner(track)
                        }else{
                            HStack(spacing:16){
                                SongArtwork(track:track,size:88)
                                VStack(alignment:.leading,spacing:6){Text(track.displayTitle).font(.title2.bold());Text(track.artist).foregroundStyle(.secondary);Text(track.timeLabel).font(.caption)}
                                Spacer(minLength:0)
                            }
                        }
                        Button{ editingTrack=track }label:{
                            if spectrum{
                                HStack(spacing:10){
                                    SpectrumIcon(symbol:"pencil",size:21)
                                    Text("EDIT SONG INFORMATION").font(.subheadline.weight(.heavy)).italic().lineLimit(2)
                                    Spacer(minLength:4);SpectrumIcon(symbol:"arrow.right",size:20)
                                }.foregroundStyle(statsAccent).padding(.horizontal,14).frame(minHeight:48)
                                    .background(SpectrumStyle.surface).overlay{Rectangle().strokeBorder(statsAccent.opacity(0.45))}
                            }else{
                                Label("Edit song information",systemImage:"pencil").font(.subheadline.weight(.semibold)).frame(maxWidth:.infinity).padding(.vertical,13).foregroundStyle(ThemeStyle.accent(GamePreferences.theme)).referenceCard()
                            }
                        }.buttonStyle(MenuMotionButtonStyle())
                        Text(spectrum ? L10n.text("RECORDS / ")+game.chartEngine.title.uppercased():L10n.text("Records · ")+game.chartEngine.title).font(.headline.weight(.heavy)).modifier(SpectrumConditionalItalic(enabled:spectrum))
                        if track.legacyBest>0 {Text(L10n.format("Legacy best: %@ pts · before separate engine records", track.legacyBest.formatted(.number.locale(L10n.locale)))).font(.caption).foregroundStyle(.secondary)}
                        VStack(spacing:0){
                            ForEach(Difficulty.allCases){mode in
                                HStack{
                                    Text(L10n.text(mode.rawValue))
                                    Spacer()
                                    Text(L10n.format("%@ pts", track.record(for:mode,engine:game.chartEngine).formatted(.number.locale(L10n.locale)))).foregroundStyle(ThemeStyle.medal).monospacedDigit()
                                    Text(L10n.count("%lld clears", track.clears(for:mode,engine:game.chartEngine))).foregroundStyle(.secondary) .multilineTextAlignment(.trailing).frame(minWidth:76,alignment:.trailing)
                                }.font(.subheadline).padding(.vertical,10)
                                Divider()
                            }
                        }
                        let records=game.history.filter{$0.fingerprint==track.fingerprint}
                        if spectrum{
                            Text("LATEST SESSION").font(.headline.weight(.heavy)).italic()
                            SpectrumStatsStrip(values:[("SESSIONS",String(records.count)),("MISSES",String(records.reduce(0){$0+$1.totalMisses}))])
                            if let latest=records.first{ResultsDetail(record:latest).background(SpectrumStyle.surface)}
                            Button{pageMotion{historyOpen=true}}label:{SpectrumReadyLabel(title:"SESSION HISTORY",accent:statsAccent,animateOnAppear:false)}
                                .buttonStyle(MenuMotionButtonStyle())
                        }else{
                        Text(L10n.format("%@ · %@", L10n.count("%lld sessions", records.count), L10n.count("%lld misses", records.reduce(0){$0+$1.totalMisses}))).font(.headline)
                        if let latest=records.first{ResultsDetail(record:latest).referenceCard(16)}
                        if records.count>1{
                            Chart(Array(records.prefix(30)).reversed()){rec in LineMark(x:.value("Date",rec.date),y:.value("Accuracy",rec.accuracy)).foregroundStyle(ThemeStyle.current.accent);PointMark(x:.value("Date",rec.date),y:.value("Accuracy",rec.accuracy)).foregroundStyle(ThemeStyle.current.accent)}.chartYScale(domain:0...100).frame(height:170).padding(12).referenceCard()
                        }
                        ForEach(records.prefix(50)){rec in NavigationLink{ScrollView{ResultsDetail(record:rec)}.navigationTitle("Session results")}label:{HStack{Text(rec.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: L10n.locale)));Spacer();Text(L10n.text(rec.mode));Text(String(format:"%.1f%%",rec.accuracy)).foregroundStyle(ThemeStyle.complete)}}.font(.caption)}
                        }
                        if records.isEmpty{Text("Detailed results will appear after playing this song. Existing best scores are preserved.").font(.caption).foregroundStyle(.secondary)}
                    }.padding(20)
                }else{Text("Song removed").padding()}
                }.clipped()
            }.background((spectrum ? SpectrumStyle.base:ThemeStyle.current.screen).ignoresSafeArea()).navigationTitle("Song statistics").navigationBarTitleDisplayMode(.inline)
                .navigationBarHidden(spectrum).toolbar{ToolbarItem(placement:.confirmationAction){Button("Done"){close()}}}
        }
        .accessibilityHidden(historyOpen)
        .allowsHitTesting(!historyOpen)
        .overlay{
            if historyOpen {
                historyPage.accessibilityHidden(selectedSession != nil).allowsHitTesting(selectedSession == nil)
                    .overlay{
                        if let rec=selectedSession{sessionPage(rec).transition(reduced ? .identity:.spectrumPageSweep(accent:statsAccent))}
                    }
                    .transition(reduced ? .identity:.spectrumPageSweep(accent:statsAccent))
            }
        }
    }
    private func editor(_ track: SavedTrack, spectrum: Bool) -> some View {
        SongMetadataEditor(game: game, track: track, spectrum: spectrum, speechLanguage: $speechLanguage,
                           coverSource: $coverSource, lyricSource: $lyricSource, close: { editingTrack = nil })
    }

    var body: some View {
        trackResultsContent
            .sheet(item: Binding(get: { spectrum ? nil : editingTrack }, set: { editingTrack = $0 })) { track in
                editor(track, spectrum: false)
            }
            .fullScreenCover(item: Binding(get: { spectrum ? editingTrack : nil }, set: { editingTrack = $0 })) { track in
                editor(track, spectrum: true)
            }
    }
}
