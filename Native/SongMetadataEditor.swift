import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers

struct SongMetadataEditor: View {
    @Environment(\.musicAppearance) private var skin
    @ObservedObject var game: Game
    let track: SavedTrack
    let spectrum: Bool
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var trackID: UUID { track.id }
    let playerAccent: Color?
    private var statsAccent: Color { skin.apple ? .white : (playerAccent ?? SpectrumStyle.accent(ThemeStyle.current.accent)) }

    init(game: Game, track: SavedTrack, spectrum: Bool, speechLanguage: Binding<String>,
         coverSource: Binding<String>, lyricSource: Binding<String>, close: @escaping () -> Void, playerAccent: Color? = nil) {
        self.playerAccent = playerAccent
        _game = ObservedObject(wrappedValue: game)
        self.track = track
        self.spectrum = spectrum
        self.close = close
        _speechLanguage = speechLanguage
        _coverSource = coverSource
        _lyricSource = lyricSource
        _name = State(initialValue: track.displayTitle)
        _artist = State(initialValue: track.userArtist ?? track.metadata?.artist ?? "")
        _lyrics = State(initialValue: track.displayLyrics)
    }

    private var songEditHeader:some View{
        HStack(spacing:12){
            Button{cancelLookup();close()}label:{
                SpectrumIcon(symbol:"chevron.left",size:21).foregroundStyle(.white)
                    .frame(width:44,height:44).background(SpectrumStyle.surface)
            }.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Cancel")
            VStack(alignment:.leading,spacing:4){
                Text(playerAccent == nil ? "MAGIC TILES / SPECTRUM" : L10n.text("MUSIC LIBRARY")).font(.caption2.weight(.heavy)).tracking(1.6).foregroundStyle(.secondary)
                Text("EDIT SONG").font(L10n.font("AvenirNext-Heavy", size: 30)).italic().lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer(minLength:0)
        }.padding(.horizontal,16).padding(.vertical,10).background(SpectrumStyle.base)
    }
    private func songEditBanner(_ track:SavedTrack)->some View{
        let number=String(format:"%02d",(game.library.firstIndex(where:{$0.id==trackID}) ?? 0)+1)
        return HStack(spacing:12){
            VStack(alignment:.leading,spacing:9){
                Text(L10n.text("TRACK / ")+number).font(.caption2.weight(.heavy)).tracking(1.6).foregroundStyle(statsAccent)
                Text((name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? track.displayTitle:name).uppercased())
                    .font(L10n.font("AvenirNext-Heavy", size: 26)).italic().lineLimit(3).minimumScaleFactor(0.68)
                    .foregroundStyle(.white)
                Text((artist.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? L10n.text("Unknown artist"):artist)+" · "+track.timeLabel)
                    .font(.caption).foregroundStyle(.white.opacity(0.72)).lineLimit(2)
            }.frame(maxWidth:.infinity,alignment:.leading)
            Group{
                if let pendingCover,let image=UIImage(data:pendingCover){
                    Image(uiImage:image).resizable().scaledToFill().frame(width:86,height:86).clipped()
                }else{SongArtwork(track:track,size:86,cornerRadius:0)}
            }.padding(4).overlay{SpectrumCoverBorder(accent:statsAccent,radius:0)}
        }.padding(16).frame(minHeight:144)
            .background{SpectrumBannerPaint(palette:ThemeStyle.current,number:"",stripeTrigger:track.id.uuidString)}
    }
    private func songEditField(_ title:String,placeholder:String,text:Binding<String>)->some View{
        VStack(alignment:.leading,spacing:10){
            Text(L10n.text(title)).font(.caption2.weight(.heavy)).tracking(1).foregroundStyle(.secondary)
            TextField(placeholder,text:text).font(.body).foregroundStyle(.white).tint(statsAccent)
                .textInputAutocapitalization(.words).submitLabel(.done).frame(minHeight:32)
        }.padding(13).frame(maxWidth:.infinity,alignment:.leading).background(SpectrumStyle.surface)
    }
    private var songEditMetadata:some View{
        VStack(alignment:.leading,spacing:8){
            songEditField("TITLE",placeholder:"Title",text:$name)
            songEditField("ARTIST",placeholder:"Unknown artist",text:$artist)
            if let fields=splitFields{
                Button{
                    withAnimation(reduced ? nil:.spring(response:0.26,dampingFraction:0.77)){artist=fields.0;name=fields.1}
                }label:{
                    HStack(spacing:10){
                        SpectrumIcon(symbol:"song.split",size:20)
                        Text("Split artist & title").font(.subheadline.weight(.heavy))
                        Spacer(minLength:4);SpectrumIcon(symbol:"arrow.right",size:21)
                    }.foregroundStyle(statsAccent).padding(.horizontal,14).frame(minHeight:46)
                        .overlay{Rectangle().strokeBorder(statsAccent,lineWidth:1)}
                        .contentShape(Rectangle())
                }.buttonStyle(MenuMotionButtonStyle()).disabled(editorBusy)
                Text("Artist - Title → separate fields").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private var songEditSave:some View{
        Button{
            saveSong()
        }label:{
            SpectrumReadyLabel(title:"SAVE",accent:statsAccent,animateOnAppear:false)
        }.buttonStyle(MenuMotionButtonStyle())
            .disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || editorBusy)
            .opacity(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || editorBusy ? 0.4:1)
    }
    private func songEditorAction(_ title:String,icon:String)->some View{
        HStack(spacing:10){
            SpectrumIcon(symbol:icon,size:21).foregroundStyle(statsAccent)
            Text(L10n.text(title)).font(.subheadline.weight(.semibold)).foregroundStyle(.white).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:4)
            SpectrumIcon(symbol:"chevron.right",size:15).foregroundStyle(statsAccent)
        }.padding(.horizontal,12).padding(.vertical,9).frame(minHeight:44)
            .background(SpectrumStyle.base).contentShape(Rectangle())
    }
    private func songEditorSection(_ title:String)->some View{
        Text(L10n.text(title)).font(L10n.font("AvenirNext-Heavy", size: 21)).italic().foregroundStyle(.white)
            .frame(maxWidth:.infinity,alignment:.leading).padding(.top,8)
    }
    private var songEditLyrics:some View{
        VStack(alignment:.leading,spacing:10){
                            Text("BACKGROUND LYRICS").font(.caption2.weight(.heavy)).tracking(1).foregroundStyle(.secondary)
                            TextEditor(text:$lyrics).font(.subheadline).scrollContentBackground(.hidden).frame(minHeight:180,maxHeight:260).padding(10).background(SpectrumStyle.base)
                            Text(TimedLyrics.hasWords(lyrics) ? L10n.text("LRC timestamps found. Blank timed lines hide the lyrics during instrumental sections.") : L10n.text("No timestamps. Plain text is kept, but will not play in the background. Find timed lyrics or recognize audio locally.")).font(.caption).foregroundStyle(.secondary).padding(.bottom,8)
                            if let candidate=alternateLyrics{
                                Text(L10n.notice(candidate.description)).font(.caption).foregroundStyle(.orange)
                                Button("Use alternate LRC · check timing"){
                                    lyrics=candidate.text;alternateLyrics=nil
                                    lookupStatus="Alternate timestamps loaded. Review before saving."
                                }.buttonStyle(MenuMotionButtonStyle()).foregroundStyle(statsAccent).padding(.vertical,10).disabled(editorBusy)
                            }
                            SpectrumEditorPicker(title:"Lyrics source",selection:$lyricSource,options:TrackLookup.lyricSources.map{($0,$0)},accent:statsAccent).disabled(editorBusy).experienceTip("source")
                            Button{findLyrics()}label:{songEditorAction("Find lyrics online",icon:"magnifyingglass")}
                                .buttonStyle(MenuMotionButtonStyle()).foregroundStyle(statsAccent).disabled(editorBusy).experienceTip("find")
                            Divider()
                            if let search=webSearch("lyrics / текст песни"){
                                Link(destination:search){songEditorAction("Search lyrics in browser",icon:"song.browser")}
                                    .foregroundStyle(statsAccent)
                            }
                            Divider()
                            SpectrumEditorPicker(title:"Recognition language",selection:$speechLanguage,options:[("Device language","Device"),("English","en-US"),("Russian","ru-RU"),("Spanish","es-ES"),("French","fr-FR"),("German","de-DE"),("Japanese","ja-JP"),("Korean","ko-KR")],accent:statsAccent).disabled(editorBusy)
                            Button{transcribe()}label:{songEditorAction(lyrics.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? "Recognize lyrics with Phonon · Beta":"Synchronize lyrics with Phonon · Beta",icon:"waveform.path")}
                                .buttonStyle(MenuMotionButtonStyle()).foregroundStyle(statsAccent)
                                .disabled(editorBusy || game.audioURL(for:trackID)==nil).experienceTip("recognize")
                            Text("Phonon isolates vocals before on-device speech recognition when supported. Existing lyrics are preserved and aligned; an empty editor can generate a timestamped draft for review. Weak matches are rejected. No audio is uploaded.").font(.caption).foregroundStyle(.secondary).padding(.bottom,12)
        }.padding(12).background(SpectrumStyle.surface)
    }
    private var songEditCover:some View{
        VStack(alignment:.leading,spacing:10){
            if pendingCover==nil,let track=game.library.first(where:{$0.id==trackID}){
                SongArtwork(track:track,size:132,cornerRadius:0).frame(maxWidth:.infinity).padding(.vertical,8)
            }
                            if let pendingCover=pendingCover,let image=UIImage(data:pendingCover){
                                Image(uiImage:image).resizable().scaledToFit().frame(maxHeight:160).frame(maxWidth:.infinity).padding(.vertical,12)
                                Divider()
                            }
                            SpectrumEditorPicker(title:"Cover source",selection:$coverSource,options:TrackLookup.coverSources.map{($0,$0)},accent:statsAccent).disabled(editorBusy)
                            Button{findCover()}label:{songEditorAction("Find cover online",icon:"magnifyingglass")}
                                .buttonStyle(MenuMotionButtonStyle()).foregroundStyle(statsAccent).disabled(editorBusy)
                            Divider()
                            if let search=webSearch("album cover"){
                                Link(destination:search){songEditorAction("Search cover in browser",icon:"song.browser")}
                                    .foregroundStyle(statsAccent)
                            }
                            Divider()
                            PhotosPicker(selection:$artwork,matching:coverFilter){
                                songEditorAction("Choose cover from Photos",icon:"song.cover")
                            }.buttonStyle(MenuMotionButtonStyle()).foregroundStyle(statsAccent).disabled(editorBusy)
                            Divider()
                            Button{restoreEmbeddedCover()}label:{songEditorAction("Restore embedded cover",icon:"song.restore")}
                                .buttonStyle(MenuMotionButtonStyle()).disabled(editorBusy)
        }.padding(12).background(SpectrumStyle.surface)
    }
    @ViewBuilder private var songEditStatus:some View{
                            if lookupBusy{HStack{ProgressView();Text(L10n.notice(lookupStatus)).font(.caption);Spacer();Button("Cancel"){metadataTask?.cancel()}}.padding(.vertical,10)}
                            else if !lookupStatus.isEmpty{Text(L10n.notice(lookupStatus)).font(.caption).foregroundStyle(.secondary).padding(.top,10)}
                            if readingCover{ProgressView().padding(.top,10)}
                            if !error.isEmpty{Text(L10n.notice(error)).foregroundStyle(.orange).font(.caption).padding(.top,10)}
                            Text("Online lookups send only song title, artist, album and duration to metadata services. Review the match before saving. Local edits do not change the original audio file.").font(.footnote).foregroundStyle(.secondary).padding(.vertical,15)
    }
    private var spectrumSongEditor:some View{
        VStack(spacing:0){
            songEditHeader
            ScrollView{
                VStack(alignment:.leading,spacing:10){
                    if let track=game.library.first(where:{$0.id==trackID}){songEditBanner(track)}
                    songEditMetadata.experienceTip("edit")
                    songEditSave.experienceTip("save")
                    if !error.isEmpty{Text(L10n.notice(error)).font(.caption).foregroundStyle(.orange)}
                    songEditorSection("LYRICS")
                    songEditLyrics
                    songEditorSection("COVER")
                    songEditCover
                    songEditStatus
                }.padding(16).frame(maxWidth:620).frame(maxWidth:.infinity)
            }.scrollDismissesKeyboard(.interactively)
        }.background(SpectrumStyle.base.ignoresSafeArea()).preferredColorScheme(.dark)
    }
    private var splitFields:(String,String)? {
        for separator in [" - "," – "," — "]{
            if let range=name.range(of:separator){
                let a=String(name[..<range.lowerBound]).trimmingCharacters(in:.whitespacesAndNewlines)
                let t=String(name[range.upperBound...]).trimmingCharacters(in:.whitespacesAndNewlines)
                if !a.isEmpty && !t.isEmpty{return (a,t)}
            }
        }
        return nil
    }
    @State private var name=""
    @State private var artist=""
    @State private var lyrics=""
    @State private var artwork:PhotosPickerItem?
    @State private var pendingCover:Data?
    @State private var pendingMotion:SelectedMotionCover?
    @State private var removeCover=false
    @State private var error=""
    @State private var readingCover=false
    @State private var metadataTask:Task<Void,Never>?
    @State private var lookupBusy=false
    @State private var lookupStatus=""
    @Binding var speechLanguage: String
    @Binding var coverSource: String
    @Binding var lyricSource: String
    @State private var alternateLyrics:TrackLookup.LyricsMatch?
    private var coverFilter: PHPickerFilter {
        if #available(iOS 26.0, *) { return .any(of: [.images, .videos]) }
        return .images
    }
    private func restoreEmbeddedCover() {
        pendingCover = nil
        pendingMotion = nil
        removeCover = true
        artwork = nil
        error = ""
    }
    private func saveSong() {
        error = game.updateSongInfo(trackID, title: name, artist: artist, cover: pendingCover,
                                    restoreCover: removeCover, lyrics: lyrics, motion: pendingMotion?.url)
        if error.isEmpty { close() }
    }
    private func webSearch(_ suffix:String)->URL?{
        var parts=URLComponents(string:"https://www.google.com/search")
        parts?.queryItems=[URLQueryItem(name:"q",value:name+" "+artist+" "+suffix)]
        return parts?.url
    }
    private var editorBusy:Bool{readingCover || lookupBusy}
    private func query()->TrackLookup.Query?{
        guard let track=game.library.first(where:{$0.id==trackID}) else{return nil}
        return TrackLookup.Query(title:name,artist:artist,album:track.metadata?.album ?? "",duration:track.duration)
    }
    private func cancelLookup(){
        metadataTask?.cancel();metadataTask=nil;lookupBusy=false
    }
    private func findCover(){
        guard !editorBusy,let query=query() else{return}
        lookupBusy=true;error="";lookupStatus="Searching cover · "+coverSource+"…"
        let source=coverSource
        metadataTask=Task{@MainActor in
            defer{lookupBusy=false;metadataTask=nil}
            do{
                let match=try await TrackLookup.cover(query,source:source)
                try Task.checkCancellation()
                pendingCover=match.data;pendingMotion=nil;removeCover=false;artwork=nil
                lookupStatus="Cover found · "+match.description
            }catch is CancellationError{}
            catch{self.error=error.localizedDescription;lookupStatus=""}
        }
    }
    @MainActor private func improveTiming(reference:String,url:URL,language:String)async throws{
        let result=try await LocalLyricSpeech.transcribe(url,language:language,separationStatus:{lookupStatus=$0}){part,total in
            lookupStatus=L10n.format("Synchronizing lyrics locally · %lld/%lld", Int64(part), Int64(total))
        }
        try Task.checkCancellation()
        let aligned=await Task.detached(priority:.utility){LyricAlignment.align(reference:reference,recognized:result.lrc)}.value
        try Task.checkCancellation()
        guard let aligned=aligned else{
            lookupStatus="Original lyrics kept. Local alignment was not reliable enough."
            return
        }
        lyrics=aligned.lrc;alternateLyrics=nil
        lookupStatus=L10n.text(result.usedVocals ? "Phonon vocals · ":"Original audio · ") + L10n.format("%lld/%lld words linked. Original lyrics kept; no invented timestamps.", Int64(aligned.linked), Int64(aligned.total))
    }
    private func findLyrics(){
        guard !editorBusy,let query=query() else{return}
        lookupBusy=true;error="";lookupStatus="Searching lyrics · "+lyricSource+"…";alternateLyrics=nil
        let source=lyricSource,language=speechLanguage
        let audio=game.audioURL(for:trackID)
        metadataTask=Task{@MainActor in
            defer{lookupBusy=false;metadataTask=nil}
            do{
                let match=try await TrackLookup.lyrics(query,source:source)
                try Task.checkCancellation()
                if match.needsTimingReview{
                    alternateLyrics=match
                    lookupStatus="Timed lyrics found for another recording. Review before replacing. "+match.description
                    return
                }
                if !match.synced && TimedLyrics.hasWords(lyrics){
                    lookupStatus="Existing synchronized lyrics kept."
                }else if !TimedLyrics.needsWordTiming(lyrics) && TimedLyrics.needsWordTiming(match.text){
                    lookupStatus="Existing word timestamps kept."
                }else{
                    lyrics=match.text;alternateLyrics=nil
                    lookupStatus=(match.synced ? "Synced lyrics found · ":"Original lyrics found · ")+match.description
                }
                if TimedLyrics.needsWordTiming(lyrics),let audio=audio{
                    let reference=lyrics
                    do{try await improveTiming(reference:reference,url:audio,language:language)}
                    catch is CancellationError{throw CancellationError()}
                    catch{lookupStatus="Original lyrics kept. Local synchronization unavailable: "+error.localizedDescription}
                }
            }catch is CancellationError{}
            catch{self.error=error.localizedDescription;lookupStatus=""}
        }
    }
    private func transcribe(){
        guard !editorBusy,let url=game.audioURL(for:trackID) else{return}
        lookupBusy=true;error="";lookupStatus="Preparing local synchronization…"
        let language=speechLanguage,reference=lyrics
        metadataTask=Task{@MainActor in
            defer{lookupBusy=false;metadataTask=nil}
            do{
                if reference.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{
                    let result=try await LocalLyricSpeech.transcribe(url,language:language,generate:true,separationStatus:{lookupStatus=$0}){part,total in
                        lookupStatus=L10n.format("Recognizing lyrics locally · %lld/%lld", Int64(part), Int64(total))
                    }
                    try Task.checkCancellation()
                    // Preview in the editor; the user must explicitly save.
                    lyrics=result.lrc;alternateLyrics=nil
                    lookupStatus=L10n.format("%@ · %lld/%lld segments recognized. Review the draft and timestamps before saving.", L10n.text(result.usedVocals ? "Phonon vocals":"Original audio"), Int64(result.recognized), Int64(result.total))
                }else{try await improveTiming(reference:reference,url:url,language:language)}
            }
            catch is CancellationError{}
            catch{lookupStatus="Original lyrics kept. "+error.localizedDescription}
        }
    }
    private var editorTint: Color { skin.apple ? .white : ThemeStyle.current.accent }
    private var legacyEditor: some View {
            NavigationStack{
                ScrollView {
                    VStack(alignment:.leading,spacing:16){
                        Text("Local song information").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal,10)
                        VStack(alignment:.leading,spacing:0){
                            TextField("Title",text:$name).font(.body).padding(.vertical,16)
                            Divider()
                            TextField("Artist",text:$artist).font(.body).padding(.vertical,16)
                            if let fields=splitFields{
                                Button{
                                    withAnimation(reduced ? nil:.easeOut(duration:0.22)){artist=fields.0;name=fields.1}
                                }label:{
                                    HStack{Image(systemName:"arrow.left.arrow.right");Text("Split artist & title").font(.subheadline.bold());Spacer();SpectrumIcon(symbol:"arrow.right",size:18)}
                                        .foregroundStyle(statsAccent).padding(10).frame(minHeight:44)
                                        .overlay{Rectangle().strokeBorder(statsAccent.opacity(0.7))}
                                }.buttonStyle(MenuMotionButtonStyle()).disabled(editorBusy)
                            }
                            Divider()
                            Text("Background lyrics").font(.subheadline.bold()).padding(.top,12)
                            TextEditor(text:$lyrics).font(.subheadline).scrollContentBackground(.hidden).frame(minHeight:100,maxHeight:180)
                            Text(TimedLyrics.hasWords(lyrics) ? L10n.text("LRC timestamps found. Blank timed lines hide the lyrics during instrumental sections.") : L10n.text("No timestamps. Plain text is kept, but will not play in the background. Find timed lyrics or recognize audio locally.")).font(.caption).foregroundStyle(.secondary).padding(.bottom,8)
                            if let candidate=alternateLyrics{
                                Text(L10n.notice(candidate.description)).font(.caption).foregroundStyle(.orange)
                                Button("Use alternate LRC · check timing"){
                                    lyrics=candidate.text;alternateLyrics=nil
                                    lookupStatus="Alternate timestamps loaded. Review before saving."
                                }.buttonStyle(RippleButtonStyle()).foregroundStyle(editorTint).padding(.vertical,10).disabled(editorBusy)
                            }
                            Picker("Lyrics source",selection:$lyricSource){
                                ForEach(TrackLookup.lyricSources,id:\.self){Text($0).tag($0)}
                            }.tint(editorTint).disabled(editorBusy)
                            Button{findLyrics()}label:{Label("Find lyrics online",systemImage:"magnifyingglass").frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,10)}
                                .buttonStyle(RippleButtonStyle()).foregroundStyle(editorTint).disabled(editorBusy)
                            Divider()
                            if let search=webSearch("lyrics / текст песни"){
                                Link(destination:search){Label("Search lyrics in browser",systemImage:"safari").frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,10)}
                                    .foregroundStyle(editorTint)
                            }
                            Divider()
                            Picker("Recognition language",selection:$speechLanguage){
                                Text("Device language").tag("Device")
                                Text("English").tag("en-US")
                                Text("Russian").tag("ru-RU")
                                Text("Spanish").tag("es-ES")
                                Text("French").tag("fr-FR")
                                Text("German").tag("de-DE")
                                Text("Japanese").tag("ja-JP")
                                Text("Korean").tag("ko-KR")
                            }.disabled(editorBusy)
                            Button{transcribe()}label:{Label(lyrics.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? "Recognize lyrics with Phonon · Beta":"Synchronize lyrics with Phonon · Beta",systemImage:"waveform.path").frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,10)}
                                .buttonStyle(RippleButtonStyle()).foregroundStyle(editorTint)
                                .disabled(editorBusy || game.audioURL(for:trackID)==nil)
                            Text("Phonon isolates vocals before on-device speech recognition when supported. Existing lyrics are preserved and aligned; an empty editor can generate a timestamped draft for review. Weak matches are rejected. No audio is uploaded.").font(.caption).foregroundStyle(.secondary).padding(.bottom,12)
                            Divider()
                            if let pendingCover=pendingCover,let image=UIImage(data:pendingCover){
                                Image(uiImage:image).resizable().scaledToFit().frame(maxHeight:160).frame(maxWidth:.infinity).padding(.vertical,12)
                                Divider()
                            }
                            Picker("Cover source",selection:$coverSource){
                                ForEach(TrackLookup.coverSources,id:\.self){Text($0).tag($0)}
                            }.tint(editorTint).disabled(editorBusy)
                            Button{findCover()}label:{Label("Find cover online",systemImage:"magnifyingglass").frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,12)}
                                .buttonStyle(RippleButtonStyle()).foregroundStyle(editorTint).disabled(editorBusy)
                            Divider()
                            if let search=webSearch("album cover"){
                                Link(destination:search){Label("Search cover in browser",systemImage:"safari").frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,10)}
                                    .foregroundStyle(editorTint)
                            }
                            Divider()
                            PhotosPicker(selection:$artwork,matching:coverFilter){
                                Label("Choose cover from Photos",systemImage:"photo").frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,16)
                            }.buttonStyle(RippleButtonStyle()).foregroundStyle(skin.apple ? .white : ThemeStyle.accent(GamePreferences.theme)).disabled(editorBusy)
                            Divider()
                            Button("Restore embedded cover"){restoreEmbeddedCover()}
                                .buttonStyle(RippleButtonStyle()).foregroundStyle(skin.apple ? .white : ThemeStyle.accent(GamePreferences.theme)).padding(.vertical,16).disabled(editorBusy)
                            Divider()
                            if lookupBusy{HStack{ProgressView();Text(L10n.notice(lookupStatus)).font(.caption);Spacer();Button("Cancel"){metadataTask?.cancel()}}.padding(.vertical,10)}
                            else if !lookupStatus.isEmpty{Text(L10n.notice(lookupStatus)).font(.caption).foregroundStyle(.secondary).padding(.top,10)}
                            if readingCover{ProgressView().padding(.top,10)}
                            if !error.isEmpty{Text(L10n.notice(error)).foregroundStyle(.orange).font(.caption).padding(.top,10)}
                            Text("Online lookups send only song title, artist, album and duration to metadata services. Review the match before saving. Local edits do not change the original audio file.").font(.footnote).foregroundStyle(.secondary).padding(.vertical,15)
                        }.padding(.horizontal,17).referenceCard(16)
                    }.padding(17)
                }.background((skin.apple ? Color.black : spectrum ? SpectrumStyle.base:ThemeStyle.current.screen).ignoresSafeArea()).navigationTitle("Edit song").navigationBarTitleDisplayMode(.large).toolbar{
                    ToolbarItem(placement:.cancellationAction){Button("Cancel"){cancelLookup();close()}}
                    ToolbarItem(placement:.confirmationAction){Button("Save"){
                        saveSong()
                    }.disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || editorBusy)}
                }
            }
    }

    var body: some View {
        Group {
            if spectrum { spectrumSongEditor.modifier(FirstExperienceSpotlight(accent:statsAccent)) } else { legacyEditor }
        }
        .interactiveDismissDisabled(editorBusy)
        .onDisappear { cancelLookup() }
        .task(id: artwork) {
            guard let item = artwork else {
                readingCover = false
                return
            }
            readingCover = true
            error = ""
            defer { if !Task.isCancelled { readingCover = false } }
            let movie = item.supportedContentTypes.contains { $0.conforms(to: .movie) || $0.conforms(to: .video) }
            do {
                if movie {
                    guard let selection = try await item.loadTransferable(type: SelectedMotionCover.self)
                    else { throw CocoaError(.fileReadCorruptFile) }
                    guard !Task.isCancelled, artwork == item else { return }
                    pendingMotion = selection
                    pendingCover = selection.preview
                } else {
                    guard let data = try await item.loadTransferable(type: Data.self),
                          let jpeg = await Task.detached(priority: .utility, operation: { CoverCache.jpeg(data) }).value
                    else { throw CocoaError(.fileReadCorruptFile) }
                    guard !Task.isCancelled, artwork == item else { return }
                    pendingMotion = nil
                    pendingCover = jpeg
                }
                removeCover = false
            } catch {
                if !Task.isCancelled, artwork == item {
                    self.error = movie ? "Choose a 1:1 or 3:4 video up to 30 seconds, 60 fps and 24 MiB." : "Cannot read image."
                    artwork = nil
                }
            }
        }
    }
}
