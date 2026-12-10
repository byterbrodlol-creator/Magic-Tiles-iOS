import SwiftUI
import UniformTypeIdentifiers

struct MPTrackPicker:View {
    @ObservedObject var game:Game
    let accent:Color
    let background:Color
    let selected:UUID?
    let choose:(SavedTrack)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var query=""
    @State private var sort="Recent"
    @State private var sortOpen=false
    @State private var candidate:UUID?
    @State private var importingTrack=false
    @State private var importError=""
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var ink:Color{SpectrumStyle.accent(accent)}
    private var tracks:[SavedTrack]{
        let term=query.trimmingCharacters(in:.whitespacesAndNewlines)
        let list=game.library.filter{term.isEmpty || $0.displayTitle.localizedCaseInsensitiveContains(term) || $0.artist.localizedCaseInsensitiveContains(term)}
        return sort=="Title" ? list.sorted{$0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending}:list.sorted{($0.lastPlayed ?? $0.addedAt ?? .distantPast)>($1.lastPlayed ?? $1.addedAt ?? .distantPast)}
    }
    var body:some View{
        Group{if SpectrumStyle.enabled{spectrumBody}else{legacyBody}}
            .interactiveDismissDisabled(game.loading)
            .fileImporter(isPresented:$importingTrack,allowedContentTypes:[.audio,.mpeg4Movie],allowsMultipleSelection:false){result in
                switch result {
                case .success(let urls):if !game.loading{game.loadMany(urls)}
                case .failure(let error):importError=error.localizedDescription
                }
            }
    }
    @ViewBuilder private var importControl:some View {
        if game.loading {
            VStack(alignment:.leading,spacing:4){
                ProgressView(value:min(1,max(0,game.analysisProgress)))
                Text(L10n.notice(game.status)).font(.caption).foregroundStyle(.secondary)
                if game.canCancelAnalysis{Button("Cancel import",action:game.cancelAnalysis).font(.caption.bold())}
            }
        }else{
            Button{importError="";importingTrack=true}label:{
                if SpectrumStyle.enabled{SpectrumActionLabel(title:"Import audio",icon:"square.and.arrow.down",accent:ink)}
                else{Label("Import audio",systemImage:"square.and.arrow.down").frame(minHeight:44)}
            }.buttonStyle(MenuMotionButtonStyle())
            if !importError.isEmpty{Text(L10n.notice(importError)).font(.caption).foregroundStyle(.secondary)}
            else if game.status.hasPrefix("Audio import failed") || game.status.hasPrefix("Could not import"){Text(L10n.notice(game.status)).font(.caption).foregroundStyle(.secondary)}
        }
    }
    private var pickerHeader:some View{
        HStack(spacing:12){
            Button{if candidate != nil{withAnimation(reduced ? nil:.easeOut(duration:0.22)){candidate=nil}}else{dismiss()}}label:{
                SpectrumToolbarIcon(symbol:candidate==nil ? "xmark":"chevron.left",accent:ink)
            }.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel(candidate==nil ? L10n.text("Close"):L10n.text("Back"))
            VStack(alignment:.leading,spacing:4){
                Text("MAGIC TILES / SPECTRUM").font(.caption2.weight(.heavy)).tracking(1).foregroundStyle(.secondary)
                Text(candidate==nil ? L10n.text("CHOOSE A SONG"):L10n.text("SHARE TRACK")).font(L10n.font("AvenirNext-Heavy", size: 26)).italic().lineLimit(2)
            };Spacer(minLength:0)
        }.padding(.horizontal,16).padding(.vertical,8).background(SpectrumStyle.base)
    }
    private var searchPanel:some View{
        VStack(spacing:8){
            HStack(spacing:10){
                SpectrumIcon(symbol:"magnifyingglass",size:20).foregroundStyle(ink)
                TextField("Search songs or artists",text:$query).autocorrectionDisabled().tint(ink)
                if !query.isEmpty{
                    Button{query=""}label:{SpectrumIcon(symbol:"xmark",size:16).frame(width:44,height:44)}
                        .buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Clear search")
                }
            }.padding(.leading,12).padding(.trailing,4).frame(minHeight:48).background(SpectrumStyle.surface)
            HStack{
                Text(L10n.count("%lld TRACKS", tracks.count)).font(.caption2.weight(.heavy)).tracking(1).foregroundStyle(.secondary)
                Spacer()
                Button{withAnimation(reduced ? nil:.easeOut(duration:0.22)){sortOpen.toggle()}}label:{
                    HStack(spacing:7){
                        SpectrumIcon(symbol:"arrow.up.arrow.down",size:18)
                        Text(sort).font(.caption.weight(.heavy))
                        SpectrumIcon(symbol:"chevron.down",size:14).rotationEffect(.degrees(sortOpen ? 180:0))
                    }.foregroundStyle(ink).frame(minHeight:44)
                }.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Sort: "+sort)
            }
            if sortOpen{
                SpectrumChoiceList(options:["Recent","Title"],selected:sort=="Recent" ? 0:1,accent:ink){i in
                    withAnimation(reduced ? nil:.spring(response:0.26,dampingFraction:0.77)){sort=i==0 ? "Recent":"Title";sortOpen=false}
                }.transition(.opacity.combined(with:.offset(y:-4)))
            }
        }.padding(.horizontal,16)
    }
    private func spectrumRow(_ track:SavedTrack)->some View{
        Button{
            withAnimation(reduced ? nil:.easeOut(duration:0.22)){candidate=track.id}
        }label:{
            HStack(spacing:12){
                SongArtwork(track:track,size:57,cornerRadius:0).padding(3)
                    .overlay{if selected==track.id{SpectrumCoverBorder(accent:ink,radius:0)}}
                VStack(alignment:.leading,spacing:4){
                    Text(track.displayTitle).font(.subheadline.weight(.heavy)).foregroundStyle(.white).lineLimit(1)
                    Text(L10n.artist(track)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if let bpm=track.bpm{Text(L10n.format("%lld BPM", Int64(Int(bpm.rounded())))).font(.caption2.weight(.bold)).foregroundStyle(ink)}
                };Spacer(minLength:4)
                Text(track.timeLabel).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                SpectrumIcon(symbol:selected==track.id ? "checkmark":"chevron.right",size:16).foregroundStyle(ink)
            }.padding(.vertical,7).frame(minHeight:77).contentShape(Rectangle())
        }.buttonStyle(MenuMotionButtonStyle()).accessibilityAddTraits(selected==track.id ? .isSelected:[])
    }
    private var spectrumList:some View{
        VStack(spacing:0){
            searchPanel
            ScrollView{
                LazyVStack(spacing:0){
                    if tracks.isEmpty{Text(game.library.isEmpty ? L10n.text("Import audio to add your first song."):L10n.text("No matching songs.")).font(.subheadline).foregroundStyle(.secondary).padding(24)}
                    ForEach(tracks){track in
                        spectrumRow(track)
                        Divider().overlay(Color.white.opacity(0.06))
                    }
                }.padding(.horizontal,16)
            }.scrollDismissesKeyboard(.interactively).clipped()
        }
    }
    private func sharePage(_ track:SavedTrack)->some View{
        ScrollView{
            VStack(alignment:.leading,spacing:14){
                HStack(spacing:12){
                    VStack(alignment:.leading,spacing:6){
                        Text("SELECTED TRACK").font(.caption2.weight(.heavy)).tracking(1).foregroundStyle(ink)
                        Text(track.displayTitle.uppercased()).font(L10n.font("AvenirNext-Heavy", size: 24)).italic().lineLimit(3)
                        Text(L10n.artist(track)+" · "+track.timeLabel).font(.caption).foregroundStyle(.white.opacity(0.75))
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    SongArtwork(track:track,size:82,cornerRadius:0)
                }.padding(16).background{SpectrumBannerPaint(palette:ThemeStyle.current,number:"")}
                Text("PRIVATE ROOM").font(.headline.weight(.heavy)).italic()
                Text("Participants can receive the original audio, cover, lyrics, and tile map. Use files you have permission to share.")
                    .font(.subheadline).foregroundStyle(.secondary).padding(12).frame(maxWidth:.infinity,alignment:.leading).background(SpectrumStyle.surface)
                Button{choose(track)}label:{SpectrumReadyLabel(title:"SHARE AND PREPARE",accent:ink,animateOnAppear:false)}.buttonStyle(MenuMotionButtonStyle()).disabled(game.loading).experienceTip("share")
                Button{withAnimation(reduced ? nil:.easeOut(duration:0.22)){candidate=nil}}label:{SpectrumActionLabel(title:"Cancel",icon:"xmark",accent:ink)}.buttonStyle(MenuMotionButtonStyle())
            }.padding(16)
        }.modifier(FirstExperienceSpotlight(accent:ink))
    }
    private var spectrumBody:some View{
        VStack(spacing:0){
            pickerHeader
            if candidate==nil{importControl.padding(.horizontal,16)}
            ZStack{
                spectrumList.accessibilityHidden(candidate != nil).allowsHitTesting(candidate==nil)
                if let track=game.library.first(where:{$0.id==candidate}){
                    sharePage(track).frame(maxWidth:.infinity,maxHeight:.infinity).background(SpectrumStyle.base)
                        .transition(.offset(x:20).combined(with:.opacity))
                }
            }.clipped()
        }.background(SpectrumStyle.base.ignoresSafeArea()).preferredColorScheme(.dark)
    }
    private var legacyBody:some View{
        VStack(alignment:.leading,spacing:14){
            HStack{
                Text("Choose a song").font(L10n.font("AvenirNext-Heavy", size: 26))
                Spacer()
                Button{dismiss()}label:{Image(systemName:"xmark").font(.headline).frame(width:44,height:44).background(Color.white.opacity(0.08),in:Circle())}.buttonStyle(RippleButtonStyle(color:accent))
            }
            HStack{
                Image(systemName:"magnifyingglass").foregroundStyle(accent)
                TextField("Search songs or artists",text:$query).autocorrectionDisabled()
                if !query.isEmpty{Button{query=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(RippleButtonStyle(color:accent))}
            }.padding(13).background(Color.white.opacity(0.08),in:RoundedRectangle(cornerRadius:11))
            HStack{
                Text(L10n.count("%lld tracks", tracks.count)).font(.caption.bold()).foregroundStyle(.secondary)
                Spacer()
                Menu{Button("Recent"){sort="Recent"};Button("Title"){sort="Title"}}label:{Label(sort,systemImage:"arrow.up.arrow.down").font(.caption.bold()).foregroundStyle(accent)}
            }
            importControl
            ScrollView{
                LazyVStack(spacing:7){
                    if tracks.isEmpty{Text(game.library.isEmpty ? L10n.text("Import audio to add your first song."):L10n.text("No matching songs.")).font(.subheadline).foregroundStyle(.secondary).padding(24)}
                    ForEach(tracks){track in
                        Button{if !game.loading{choose(track)}}label:{
                            HStack(spacing:12){
                                SongArtwork(track:track,size:57,cornerRadius:SpectrumStyle.enabled ? 0:8)
                                    .padding(SpectrumStyle.enabled ? 3:0)
                                    .overlay{if SpectrumStyle.enabled && selected==track.id{SpectrumCoverBorder(accent:SpectrumStyle.accent(accent),radius:0)}}
                                VStack(alignment:.leading,spacing:4){
                                    Text(track.displayTitle).font(.headline).foregroundStyle(.white).lineLimit(1)
                                    Text(L10n.artist(track)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    if let bpm=track.bpm{Text(L10n.format("%lld BPM", Int64(Int(bpm.rounded())))).font(.caption2).foregroundStyle(accent)}
                                }
                                Spacer(minLength:2)
                                Text(track.timeLabel).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                Image(systemName:selected==track.id ? "checkmark.circle.fill":"chevron.right").font(.caption.bold()).foregroundStyle(accent)
                            }.padding(10).background(Color.white.opacity(0.06),in:RoundedRectangle(cornerRadius:12))
                             .overlay{RoundedRectangle(cornerRadius:12).strokeBorder(!SpectrumStyle.enabled && selected==track.id ? accent:Color.clear)}
                        }.buttonStyle(RippleButtonStyle(color:accent))
                    }
                }
            }.scrollDismissesKeyboard(.interactively)
        }.padding(18).background(background.ignoresSafeArea()).preferredColorScheme(.dark).tint(accent)
    }
}
