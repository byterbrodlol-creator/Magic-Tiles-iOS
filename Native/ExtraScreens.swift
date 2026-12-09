import SwiftUI
import UIKit
import AVFoundation
import UniformTypeIdentifiers
import Charts

enum GamePreferences {
    static var theme:String { UserDefaults.standard.string(forKey:"MT.theme") ?? "Classic" }
    static var particlePreset:String {MotionDesignTimeline.canonicalPreset(UserDefaults.standard.string(forKey:"MT.particlePreset") ?? "Auto")}
    static var particles:Double { UserDefaults.standard.object(forKey:"MT.particles") as? Double ?? 1 }
    static var rollingScore:Bool { UserDefaults.standard.object(forKey:"MT.rollingScore") as? Bool ?? true }
    static var floatingPoints:Bool { UserDefaults.standard.object(forKey:"MT.floatingPoints") as? Bool ?? true }
    static var lyricWave:Bool {UserDefaults.standard.object(forKey:"MT.lyricWave") as? Bool ?? false}
    static var lyricWords:Bool{UserDefaults.standard.object(forKey:"MT.lyricWords") as? Bool ?? true}
    static var semanticHighlighting:Bool{UserDefaults.standard.object(forKey:"MT.semanticHighlighting") as? Bool ?? true}
    static var colorWords:Bool{UserDefaults.standard.object(forKey:"MT.colorWords") as? Bool ?? true}
    static var kineticTransition:String {UserDefaults.standard.string(forKey:"MT.kineticTransition") ?? "Auto"}
    static var cinematicEffect:String {UserDefaults.standard.string(forKey:"MT.cinematicEffect") ?? "Auto"}
    static var kineticAccentLimit:Int {min(2,max(0,UserDefaults.standard.object(forKey:"MT.kineticAccentLimit") as? Int ?? 2))}
    static var lyricStyle:String {UserDefaults.standard.string(forKey:"MT.lyricStyle") ?? "Wave"}
    static var lyricOpacity:Double {min(0.22,max(0.05,UserDefaults.standard.object(forKey:"MT.lyricOpacity") as? Double ?? 0.12))}
    static var beatPulse:Bool {UserDefaults.standard.object(forKey:"MT.beatPulse") as? Bool ?? true}
    static var beatReactiveColor:Bool {UserDefaults.standard.bool(forKey:"MT.beatReactiveColor")}
    static var colorSensitivity:Double {ColorSensitivity.unit(UserDefaults.standard.object(forKey:"MT.colorSensitivity") as? Double ?? ColorSensitivity.defaultValue)}
    static var hitColor:String {UserDefaults.standard.string(forKey:"MT.hitColor") ?? "White"}
    static var flashes:Bool { UserDefaults.standard.object(forKey:"MT.flashes") as? Bool ?? true }
    static var volume:Double { UserDefaults.standard.object(forKey:"MT.volume") as? Double ?? 1 }
    static var vibration:Double { UserDefaults.standard.object(forKey:"MT.vibration") as? Double ?? 1 }
    static var fps:Int { UserDefaults.standard.integer(forKey:"MT.fps") }
}
struct GameSettings:View {
    @ObservedObject var game:Game
    @Environment(\.dismiss) private var dismiss
    var embedded=false
    @AppStorage("MT.interfaceStyle") private var interfaceStyle="Spectrum"
    @AppStorage("MT.theme") private var theme="Classic"
    @AppStorage("MT.particles") private var particles=1.0
    @AppStorage("MT.particlePreset") private var particlePreset="Auto"
    @AppStorage("MT.flashes") private var flashes=true
    @AppStorage("MT.beatPulse") private var beatPulse=true
    @AppStorage("MT.beatReactiveColor") private var beatReactiveColor=false
    @AppStorage("MT.colorSensitivity") private var colorSensitivity=ColorSensitivity.defaultValue
    @AppStorage("MT.lyricWave") private var lyricWave=false
    @AppStorage("MT.lyricOpacity") private var lyricOpacity=0.12
    @AppStorage("MT.lyricStyle") private var lyricStyle="Wave"
    @AppStorage("MT.lyricWords") private var lyricWords=true
    @AppStorage("MT.semanticHighlighting") private var semanticHighlighting=true
    @AppStorage("MT.colorWords") private var colorWords=true
    @AppStorage("MT.kineticTransition") private var kineticTransition="Auto"
    @AppStorage("MT.cinematicEffect") private var cinematicEffect="Auto"
    @AppStorage("MT.kineticAccentLimit") private var kineticAccentLimit=2
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("MT.hitColor") private var hitColor="White"
    @AppStorage("MT.rollingScore") private var rollingScore=true
    @AppStorage("MT.floatingPoints") private var floatingPoints=true
    @AppStorage("MT.pauseBeforeCrowns") private var pauseBeforeCrowns=true
    @AppStorage("MT.pauseBeforeEndless") private var pauseBeforeEndless=true
    @AppStorage("MT.volume") private var volume=1.0
    @AppStorage("MT.vibration") private var vibration=1.0
    @AppStorage("MT.fps") private var fps=0
    @AppStorage("MT.cloud") private var cloud=false
    @AppStorage("MT.customThemeRevision") private var customThemeRevision=0
    @State private var timing=false
    @State private var playlists=false

    private var spectrumSettings:Bool{interfaceStyle != "Legacy"}
    private var spectrumInk:Color{SpectrumStyle.accent(ThemeStyle.accent(theme))}
    private var themeKeys:[String]{ThemeStyle.builtInThemes+ThemeStyle.savedThemes.map(\.key)}
    private var engineSummary:String{game.chartEngine.title}
    private var cloudSummary:String{cloud ? "Sync enabled":"Sync disabled"}

    var body:some View {
        NavigationStack {
            if spectrumSettings{
                spectrumSettingsRoot
                    .toolbar(.hidden,for:.navigationBar)
            }else{
            List {
                Section("Personalize") {
                    NavigationLink { appearanceSettings } label: {
                        SettingsCategoryLabel(symbol:"paintpalette",title:"Appearance",detail:"Themes, backgrounds and particles",tint:ThemeStyle.accent(theme))
                    }
                    NavigationLink { lyricsSettings } label: {
                        SettingsCategoryLabel(symbol:"text.quote",title:"Lyrics",detail:"Animation, typography and highlights",tint:ThemeStyle.accent(theme))
                    }
                }
                Section("Gameplay") {
                    NavigationLink { gameplaySettings } label: {
                        SettingsCategoryLabel(symbol:"square.grid.3x3.fill",title:"Gameplay",detail:engineSummary+" engine and hit feedback",tint:ThemeStyle.accent(theme))
                    }
                    NavigationLink { audioSettings } label: {
                        SettingsCategoryLabel(symbol:"speaker.wave.2",title:"Audio & haptics",detail:"Volume, vibration and calibration",tint:ThemeStyle.accent(theme))
                    }
                    Button { playlists=true } label: {
                        SettingsCategoryLabel(symbol:"music.note.list",title:"Library",detail:"Manage playlists and saved music",tint:ThemeStyle.accent(theme))
                    }
                    .foregroundStyle(.primary)
                }
                Section("System") {
                    NavigationLink { performanceSettings } label: {
                        SettingsCategoryLabel(symbol:"speedometer",title:"Performance",detail:fps==0 ? "Automatic frame rate":"\(fps) FPS",tint:ThemeStyle.accent(theme))
                    }
                    NavigationLink { cloudSettings } label: {
                        SettingsCategoryLabel(symbol:"icloud",title:"iCloud",detail:cloudSummary,tint:ThemeStyle.accent(theme))
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(ThemeStyle.current.screen.ignoresSafeArea())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement:.confirmationAction) {
                    if !embedded{Button("Done"){dismiss()}.font(.subheadline.weight(.semibold))}
                }
            }
            }
        }
        .onChange(of:customThemeRevision){_ in}
        .tint(ThemeStyle.accent(theme))
        .sheet(isPresented:$timing){TimingCalibrationView()}
        .sheet(isPresented:$playlists){PlaylistScreen(game:game)}
    }

    private func spectrumCategory(_ symbol:String,_ title:String,_ detail:String)->some View{
        HStack(spacing:12){
            Rectangle().fill(spectrumInk).frame(width:2,height:34)
            SpectrumIcon(symbol:symbol,size:21).foregroundStyle(spectrumInk).frame(width:30)
            VStack(alignment:.leading,spacing:4){
                Text(title).font(.system(size:15,weight:.semibold)).foregroundStyle(.white)
                Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }.frame(maxWidth:.infinity,alignment:.leading)
            SpectrumIcon(symbol:"chevron.right",size:14).foregroundStyle(.secondary)
        }.padding(.horizontal,12).frame(minHeight:58).background(SpectrumStyle.surface).contentShape(Rectangle())
    }
    private func spectrumDestination<V:View>(_ symbol:String,_ title:String,_ detail:String,@ViewBuilder destination:()->V)->some View{
        NavigationLink{SpectrumSettingsDestination(title:title,accent:spectrumInk,content:destination())}label:{
            spectrumCategory(symbol,title,detail)
        }.buttonStyle(MenuMotionButtonStyle())
    }
    private func spectrumSection(_ title:String)->some View{
        Text(title).font(.caption2.bold()).tracking(1.3).foregroundStyle(.secondary).padding(.top,8)
    }
    private var spectrumSettingsRoot:some View{
        ScrollView(showsIndicators:false){
            VStack(alignment:.leading,spacing:8){
                HStack{
                    VStack(alignment:.leading,spacing:6){
                        Text("MAGIC TILES / SPECTRUM").font(.caption2.bold()).tracking(1.5).foregroundStyle(.secondary)
                        Text("SETTINGS").font(.system(size:32,weight:.heavy)).italic()
                    }
                    Spacer()
                    if !embedded{Button{dismiss()}label:{SpectrumIcon(symbol:"xmark",size:20).frame(width:44,height:44)}.buttonStyle(.plain)}
                }.padding(.bottom,8)
                spectrumSection("PERSONALIZE")
                spectrumDestination("paintpalette","Appearance","Themes, backgrounds and particles"){appearanceSettings}
                spectrumDestination("text.quote","Lyrics","Animation, typography and highlights"){lyricsSettings}
                spectrumSection("GAMEPLAY")
                spectrumDestination("square.grid.3x3.fill","Gameplay",engineSummary+" engine and hit feedback"){gameplaySettings}
                spectrumDestination("speaker.wave.2","Audio & haptics","Volume, vibration and calibration"){audioSettings}
                Button{playlists=true}label:{spectrumCategory("music.note.list","Library","Manage playlists and saved music")}.buttonStyle(MenuMotionButtonStyle())
                spectrumSection("SYSTEM")
                spectrumDestination("speedometer","Performance",fps==0 ? "Automatic frame rate":"\(fps) FPS"){performanceSettings}
                spectrumDestination("icloud","iCloud",cloudSummary){cloudSettings}
            }.padding(16)
        }.background(SpectrumStyle.base)
    }
    @ViewBuilder private func settingsForm<Content:View>(@ViewBuilder content:()->Content)->some View {
        if spectrumSettings{
            ScrollView(showsIndicators:false){VStack(alignment:.leading,spacing:12){content()}.padding(16).frame(maxWidth:620).frame(maxWidth:.infinity)}
                .background(SpectrumStyle.base.ignoresSafeArea()).toggleStyle(SpectrumToggleStyle(accent:spectrumInk))
        }else{Form{content()}}
    }
    @ViewBuilder private func settingsSection<Content:View>(_ title:String,@ViewBuilder content:()->Content)->some View {
        if spectrumSettings{
            VStack(alignment:.leading,spacing:8){
                Text(title.uppercased()).font(.headline.weight(.heavy)).italic().foregroundStyle(.white).padding(.top,5)
                VStack(alignment:.leading,spacing:10){content()}.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(SpectrumStyle.surface)
            }
        }else{Section(title){content()}}
    }
    private var appearanceSettings:some View {
        settingsForm {
            settingsSection("Interface style") {
                if spectrumSettings{
                    SpectrumSegments(labels:["Spectrum","Legacy"],icons:[],selected:interfaceStyle=="Spectrum" ? 0:1,accent:spectrumInk,height:52){i in interfaceStyle=i==0 ? "Spectrum":"Legacy"}
                }else{Picker("Style",selection:$interfaceStyle){Text("Spectrum").tag("Spectrum");Text("Legacy").tag("Legacy")}}
                Text("Spectrum changes menu geometry and motion independently of the tile theme.").font(.caption).foregroundStyle(.secondary)
            }
            settingsSection("Tile theme") {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:91),spacing:10)],spacing:12) {
                    ForEach(themeKeys,id:\.self){name in
                        Button {
                            withAnimation(reduceMotion ? nil:.easeOut(duration:0.20)){theme=name}
                        } label: {
                            VStack(spacing:7) {
                                Canvas { ctx,size in
                                    let rect=CGRect(origin:.zero,size:size)
                                    ctx.fill(Path(rect),with:.linearGradient(Gradient(colors:ThemeStyle.background(name)),startPoint:.zero,endPoint:CGPoint(x:size.width,y:size.height)))
                                    RhythmPolish.tile(context:ctx,rect:CGRect(x:size.width*0.25,y:10,width:size.width*0.5,height:size.height-20),done:false,long:false,theme:name)
                                }
                                .frame(height:70)
                                .clipShape(RoundedRectangle(cornerRadius:spectrumSettings ? 0:8))
                                .overlay {
                                    RoundedRectangle(cornerRadius:9)
                                        .strokeBorder(!spectrumSettings && theme==name ? ThemeStyle.accent(name):Color.clear,lineWidth:2)
                                }
                                if spectrumSettings{
                                    SpectrumSettingCaption(title:ThemeStyle.title(name),selected:theme==name,accent:spectrumInk)
                                }else{
                                HStack(spacing:4) {
                                    Text(ThemeStyle.title(name)).font(.caption.weight(.medium)).lineLimit(1)
                                    if theme==name {
                                        Image(systemName:"checkmark.circle.fill")
                                            .font(.caption2).foregroundStyle(ThemeStyle.accent(name))
                                    }
                                }
                                .foregroundStyle(.primary)
                                }
                            }
                            .frame(maxWidth:.infinity)
                            .modifier(SpectrumSettingsCardModifier(selected:theme==name,accent:spectrumInk,spectrum:spectrumSettings))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(MenuMotionButtonStyle())
                        .accessibilityLabel(ThemeStyle.title(name)+" theme")
                        .accessibilityAddTraits(theme==name ? .isSelected:[])
                    }
                }
                .padding(.vertical,4)
                NavigationLink { GameThemeEditor(game:game) } label: {
                    Label("Theme editor",systemImage:"paintpalette")
                }
                Text("Adaptive follows the song cover. Profile Adaptive follows your saved profile colors. Save a song palette in Theme editor to keep it permanently.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            settingsSection("Background & particles") {
                VStack(alignment:.leading,spacing:8) {
                    LabeledContent("Particle density",value:"\(Int(particles*100))%")
                    SpectrumValueSlider(value:$particles,bounds:0...1,step:0.1,accent:spectrumInk,label:"Particle density")
                }
                Text("Background particles").font(.subheadline.weight(.semibold))
                LazyVGrid(columns:[GridItem(.adaptive(minimum:102),spacing:10)],spacing:12) {
                    ForEach(["Auto"]+BackdropVariation.presets+MotionDesignTimeline.presets,id:\.self){preset in
                        Button {particlePreset=preset} label: {
                            VStack(spacing:7) {
                                ZStack {
                                    TileBackdrop(clock:9.4,progress:0,combo:0,effect:nil,beatPulse:0,particleSeed:preset=="Auto" ? 11:0,previewPreset:preset,previewTheme:theme)
                                    if preset=="Auto" {
                                        Image(systemName:"shuffle").font(.system(size:24,weight:.bold)).foregroundStyle(.white).shadow(radius:3)
                                    }
                                }
                                .frame(height:78)
                                .clipShape(RoundedRectangle(cornerRadius:spectrumSettings ? 0:8))
                                .overlay {
                                    RoundedRectangle(cornerRadius:9)
                                        .strokeBorder(!spectrumSettings && particlePreset==preset ? ThemeStyle.accent(theme):Color.clear,lineWidth:2)
                                }
                                if spectrumSettings{
                                    SpectrumSettingCaption(title:preset,selected:particlePreset==preset,accent:spectrumInk)
                                }else{
                                HStack(spacing:4) {
                                    Text(preset).font(.caption.weight(.medium))
                                    if particlePreset==preset {
                                        Image(systemName:"checkmark.circle.fill").font(.caption2).foregroundStyle(ThemeStyle.accent(theme))
                                    }
                                }.foregroundStyle(.primary)
                                }
                            }
                            .frame(maxWidth:.infinity)
                            .modifier(SpectrumSettingsCardModifier(selected:particlePreset==preset,accent:spectrumInk,spectrum:spectrumSettings))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(MenuMotionButtonStyle())
                        .accessibilityLabel(preset+" particles")
                        .accessibilityAddTraits(particlePreset==preset ? .isSelected:[])
                    }
                }
                .padding(.vertical,4)
                if MotionDesignTimeline.canonicalPreset(particlePreset)==MotionDesignTimeline.preset {
                    TimelineView(.animation(minimumInterval:1.0/30)) { timeline in
                        let time=timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:26)
                        TileBackdrop(clock:time,progress:0,combo:0,effect:nil,beatPulse:0,particleSeed:0,
                                     reactiveColorFrame:beatReactiveColor ? BeatReactiveColorTimeline(times:[1,3.8,6.6,9.4,12.2,15,17.8,20.6,23.4],sensitivity:colorSensitivity).frame(at:time):nil,
                                     previewPreset:MotionDesignTimeline.preset,previewTheme:theme)
                            .aspectRatio(9.0/19.5,contentMode:.fit)
                            .frame(height:230).clipped()
                    }
                    .accessibilityLabel("Animated motion preview")
                    Text("Motion Mix follows musical phrases: calm passages use softer motion, builds expand, drops trigger faster morphs, and melodic sections favor flowing shapes and the 3D carousel. Seven compositions remain one continuous effect.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("Classic restores the original particles. Auto chooses a stable style for each song.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Beat-reactive background",isOn:$beatPulse)
                Toggle("Beat-reactive color",isOn:Binding(get:{beatReactiveColor},set:{value in
                    withAnimation(reduceMotion ? nil:.spring(response:0.32,dampingFraction:0.88)){beatReactiveColor=value}
                }))
                if beatReactiveColor {
                    VStack(alignment:.leading,spacing:8) {
                        LabeledContent("Color sensitivity",value:"\(Int((ColorSensitivity.unit(colorSensitivity)*100).rounded()))%")
                        SpectrumValueSlider(value:$colorSensitivity,bounds:0...1,step:0.1,accent:spectrumInk,label:"Color sensitivity")
                        HStack {
                            Text("Strongest accents")
                            Spacer()
                            Text("More reactive")
                        }.font(.caption2).foregroundStyle(.secondary)
                    }
                    .transition(reduceMotion ? .identity:.opacity.combined(with:.offset(y:-6)))
                    TimelineView(.animation(minimumInterval:1.0/30)) { timeline in
                        let time=timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy:18)
                        let frame=BeatReactiveColorTimeline(times:[1,2.4,3.8,5.2,6.6,8,9.4,10.8,12.2,13.6,15,16.4],sensitivity:colorSensitivity).frame(at:time)
                        TileBackdrop(clock:time,progress:0,combo:0,effect:nil,beatPulse:0,particleSeed:0,reactiveColorFrame:frame,previewPreset:"Off",previewTheme:theme)
                            .aspectRatio(9.0/19.5,contentMode:.fit).frame(height:180).clipped()
                    }.accessibilityLabel("Beat-reactive color preview")
                    .transition(reduceMotion ? .identity:.opacity)
                }
                Text("Lower sensitivity selects stronger, less frequent accents. Adaptive follows loud music; Phonon follows powerful beats and loud separated vocals. Quiet vocals are always filtered.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            let migrated=MotionDesignTimeline.canonicalPreset(particlePreset)
            if migrated != particlePreset { particlePreset=migrated }
        }
    }

    private var lyricsSettings:some View {
        settingsForm {
            settingsSection("Lyrics") {
                Toggle("Background lyrics",isOn:Binding(get:{lyricWave},set:{value in
                    withAnimation(reduceMotion ? nil:.easeInOut(duration:0.26)){lyricWave=value}
                }))
                if lyricWave {
                    VStack(alignment:.leading,spacing:12) {
                        Text("Animation style").font(.subheadline.weight(.semibold))
                        LazyVGrid(columns:[GridItem(.adaptive(minimum:102),spacing:10)],spacing:12) {
                            ForEach(["Wave","Slide Up","Kinetic","Cinematic"],id:\.self){style in
                                Button {
                                    withAnimation(reduceMotion ? nil:.easeOut(duration:0.18)){lyricStyle=style}
                                } label: {
                                    VStack(spacing:7) {
                                        LyricStyleIllustration(style:style)
                                            .frame(height:78)
                                            .clipShape(RoundedRectangle(cornerRadius:spectrumSettings ? 0:8))
                                            .overlay {
                                                RoundedRectangle(cornerRadius:9)
                                                    .strokeBorder(!spectrumSettings && lyricStyle==style ? ThemeStyle.accent(theme):Color.clear,lineWidth:2)
                                            }
                                if spectrumSettings{
                                    SpectrumSettingCaption(title:style,selected:lyricStyle==style,accent:spectrumInk)
                                }else{
                                        HStack(spacing:4) {
                                            Text(style).font(.caption.weight(.medium))
                                            if lyricStyle==style {
                                                Image(systemName:"checkmark.circle.fill").font(.caption2).foregroundStyle(ThemeStyle.accent(theme))
                                            }
                                        }.foregroundStyle(.primary)
                                }
                                    }
                                    .frame(maxWidth:.infinity)
                                    .modifier(SpectrumSettingsCardModifier(selected:lyricStyle==style,accent:spectrumInk,spectrum:spectrumSettings))
                            .contentShape(Rectangle())
                                }
                                .buttonStyle(MenuMotionButtonStyle())
                                .accessibilityLabel(style+" lyrics")
                                .accessibilityAddTraits(lyricStyle==style ? .isSelected:[])
                            }
                        }
                    }
                    .padding(.vertical,4)
                }
            }
            if lyricWave {
                settingsSection("Text & highlights") {
                    if lyricStyle=="Kinetic" || lyricStyle=="Cinematic" {
                        Toggle("Sync to word timestamps",isOn:$lyricWords)
                    }
                    Toggle("Semantic highlighting",isOn:$semanticHighlighting)
                    Text("Meaningful words use the current theme's accent colors. English and Russian; offline.")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Color words",isOn:$colorWords)
                    Text("Color names blend with the theme. Highlights are more vivid than ordinary lyrics; rainbow uses three slowly moving neighboring hues.")
                        .font(.caption).foregroundStyle(.secondary)
                    if semanticHighlighting || colorWords {
                        SemanticHighlightPreview(theme:theme).frame(height:44)
                        if semanticHighlighting {
                            Text(game.lyricTicker.map{"\($0.semanticWordCount) highlighted words in this song."} ?? "Import a song with lyrics to see its highlights.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text("Lyrics stay behind the tiles and disappear during instrumental passages.")
                        .font(.caption).foregroundStyle(.secondary)
                    VStack(alignment:.leading,spacing:7) {
                        LabeledContent("Lyrics visibility",value:"\(Int(lyricOpacity*100/0.22))%")
                        SpectrumValueSlider(value:$lyricOpacity,bounds:0.05...0.22,step:0.01,accent:spectrumInk,label:"Lyrics visibility")
                    }
                    Text(game.lyricTicker?.wordTimingSummary ?? "No lyrics. Find or recognize them in Edit song.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if lyricWave && lyricStyle=="Kinetic" {
                settingsSection("Kinetic typography") {
                    Picker("Transition",selection:Binding(get:{KineticTransition.normalizedSelection(kineticTransition)},set:{kineticTransition=$0})) {
                        ForEach(KineticTransition.choices,id:\.self){name in Text(name).tag(name)}
                    }
                    Picker("Letter animation",selection:$kineticAccentLimit) {
                        Text("Off").tag(0)
                        Text("1 accent word").tag(1)
                        Text("Up to 2 accent words").tag(2)
                    }
                    Text("Spring Type-In uses matching letter trajectories and finishes before the next word cue. Auto shuffles transitions.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if lyricWave && lyricStyle=="Cinematic" {
                settingsSection("Cinematic typography") {
                    Picker("Text effect",selection:$cinematicEffect) {
                        ForEach(CinematicEffect.choices,id:\.self){name in Text(name).tag(name)}
                    }
                    Text("Chromatic Burst uses brief color separation; Morph Focus brings text into focus; 3D Camera moves through perspective. Effects remain inside the lyric area.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Lyrics")
        .navigationBarTitleDisplayMode(.inline)
        .animation(reduceMotion ? nil:.easeInOut(duration:0.22),value:lyricWave)
        .animation(reduceMotion ? nil:.easeInOut(duration:0.18),value:lyricStyle)
    }

    private var gameplaySettings:some View {
        settingsForm {
            settingsSection("Chart engine") {
                HStack(alignment:.top,spacing:18) {
                    ForEach(ChartEngine.selectable){engine in
                        VStack(alignment:.leading,spacing:8) {
                            Button {game.setChartEngine(engine)} label: {
                                VStack(spacing:4){
                                    EngineArtwork(engine:engine)
                                        .frame(maxWidth:112).aspectRatio(1,contentMode:.fit)
                                        .clipShape(RoundedRectangle(cornerRadius:spectrumSettings ? 0:12))
                                        .padding(5)
                                        .overlay{
                                            if !spectrumSettings{RoundedRectangle(cornerRadius:16).strokeBorder(game.chartEngine==engine ? ThemeStyle.accent(theme):Color.clear,lineWidth:2)}
                                        }
                                        .frame(maxWidth:.infinity)
                                    if spectrumSettings{SpectrumSettingCaption(title:engine.rawValue,selected:game.chartEngine==engine,accent:spectrumInk,large:true)}
                                }.modifier(SpectrumSettingsCardModifier(selected:game.chartEngine==engine,accent:spectrumInk,spectrum:spectrumSettings))
                            }
                            .buttonStyle(MenuMotionButtonStyle())
                            .disabled(game.loading || game.playing)
                            .accessibilityLabel(engine.rawValue)
                            .accessibilityAddTraits(game.chartEngine==engine ? .isSelected:[])
                            if !spectrumSettings{Text(engine.rawValue).font(.subheadline.weight(.semibold)).lineLimit(2)}
                            Text(engine.description).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        }
                        .frame(maxWidth:.infinity,alignment:.leading)
                    }
                }
                .padding(.vertical,6)
                Text(game.customActive ? "Custom map is active. The selected engine applies to automatic maps." : "Changing engine regenerates automatic maps without deleting songs, records or custom maps.")
                    .font(.caption).foregroundStyle(.secondary)
                if game.loading || game.playing {
                    Label("Engine selection is unavailable during analysis or gameplay.",systemImage:"info.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            settingsSection("Stage transitions") {
                Toggle("Pause before Crown Mode",isOn:$pauseBeforeCrowns)
                Toggle("Pause before Endless Mode",isOn:$pauseBeforeEndless)
                Text("Skip the optional three-second break. The normal approach, medals and speed progression remain unchanged.").font(.caption).foregroundStyle(.secondary)
            }
            settingsSection("Gameplay feedback") {
                Toggle("Impact flashes",isOn:$flashes)
                if spectrumSettings{SpectrumHitColorPicker(selection:$hitColor,accent:spectrumInk)}
                else{
                    Picker("Tile hit color",selection:$hitColor) {
                        ForEach(["White","Theme","Blue","Green","Violet","Gold","Judgment"],id:\.self){name in Text(name).tag(name)}
                    }
                }
                Text("Tile flashes and particles are independent of score judgments.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Rolling score in gameplay",isOn:$rollingScore)
                Toggle("Floating hold points",isOn:$floatingPoints)
                Text("Results keep their number animations.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Gameplay")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var audioSettings:some View {
        settingsForm {
            settingsSection("Levels") {
                VStack(alignment:.leading,spacing:8) {
                    LabeledContent("Music volume",value:"\(Int(volume*100))%")
                    SpectrumValueSlider(value:$volume,bounds:0...1,accent:spectrumInk,label:"Music volume")
                }
                VStack(alignment:.leading,spacing:8) {
                    LabeledContent("Vibration",value:"\(Int(vibration*100))%")
                    SpectrumValueSlider(value:$vibration,bounds:0...1,step:0.1,accent:spectrumInk,label:"Vibration")
                }
            }
            settingsSection("Audio timing") {
                Button {timing=true} label: {
                    Label("Calibrate audio timing",systemImage:"headphones")
                }
                Text("Calibration is saved separately for each audio output.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Audio & haptics")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var performanceSettings:some View {
        settingsForm {
            settingsSection("Frame rate") {
                if spectrumSettings{
                    SpectrumSegments(labels:["Auto","60 FPS","120 FPS"],icons:[],selected:fps==60 ? 1:fps==120 ? 2:0,accent:spectrumInk,height:52){i in fps=[0,60,120][i]}
                }else{
                    Picker("Frame rate",selection:$fps) {
                        Text("Auto").tag(0)
                        Text("60 FPS").tag(60)
                        Text("120 FPS").tag(120)
                    }
                }
                Text("Actual refresh rate depends on display and iOS. Reduce Motion follows the system setting.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Performance")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var cloudSettings:some View {
        settingsForm {
            settingsSection("iCloud progress") {
                Toggle("Sync progress",isOn:$cloud)
                    .onChange(of:cloud){enabled in if enabled{game.syncProgress()}}
                Button("Sync now"){game.syncProgress()}.disabled(!cloud)
                Text(game.cloudStatus).font(.caption)
                Text("Requires iCloud key-value storage entitlement in the signed app. Music files stay local.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("iCloud")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SettingsCategoryLabel:View {
    let symbol:String
    let title:String
    let detail:String
    let tint:Color
    var body:some View {
        HStack(spacing:12) {
            Image(systemName:symbol)
                .font(.system(size:19,weight:.medium))
                .foregroundStyle(tint)
                .frame(width:30,height:34)
                .accessibilityHidden(true)
            VStack(alignment:.leading,spacing:3) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            .frame(maxWidth:.infinity,alignment:.leading)
            .padding(.vertical,4)
        }
        .contentShape(Rectangle())
    }
}
// Editing happens in a draft. Cancel does not change the active theme.
struct GameThemeEditor:View {
    @ObservedObject var game:Game
    @AppStorage("MT.theme") private var theme="Classic"
    @State private var saved=ThemeStyle.savedThemes
    @State private var draft:SavedGameTheme?
    @State private var deleting:SavedGameTheme?
    @State private var error=""
    private var songs:[SavedTrack]{game.library.filter{Game.displayCoverURL($0) != nil}}
    private var studioAccent:Color{SpectrumStyle.accent(ThemeStyle.accent(theme))}
    private func studioRow(_ title:String,_ symbol:String)->some View{
        HStack(spacing:12){
            SpectrumIcon(symbol:symbol,size:22).foregroundStyle(studioAccent).frame(width:44,height:44).background(SpectrumStyle.base)
            Text(title).font(.subheadline.bold()).foregroundStyle(.white)
            Spacer(minLength:4);SpectrumIcon(symbol:"arrow.right",size:18).foregroundStyle(studioAccent)
        }.padding(8).frame(minHeight:60).background(SpectrumStyle.surface)
    }
    private var songExtraction:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:8){
                Text("Extraction uses the existing Adaptive algorithm.").font(.caption).foregroundStyle(.secondary)
                if songs.isEmpty{Text("No songs with artwork yet.").foregroundStyle(.secondary)}
                ForEach(songs){track in
                    Button{
                        guard let url=Game.displayCoverURL(track) else{return}
                        draft=SavedGameTheme(name:track.displayTitle,palette:ThemeStyle.coverPalette(url))
                    }label:{
                        HStack(spacing:10){
                            SongArtwork(track:track,size:48,cornerRadius:0)
                            VStack(alignment:.leading,spacing:4){
                                Text(track.displayTitle).font(.subheadline.bold()).foregroundStyle(.white).lineLimit(1)
                                Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            };Spacer();SpectrumIcon(symbol:"arrow.right",size:18).foregroundStyle(studioAccent)
                        }.padding(10).background(SpectrumStyle.surface)
                    }.buttonStyle(MenuMotionButtonStyle())
                }
            }.padding(16)
        }.background(SpectrumStyle.base.ignoresSafeArea()).navigationTitle("EXTRACT COLORS")
    }
    private var spectrumStudio:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:8){
                Text("MAGIC TILES / CUSTOMIZATION").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
                Text("THEME STUDIO").font(.custom("AvenirNext-Heavy",size:28)).italic()
                VStack(spacing:8){
                    Button{draft=SavedGameTheme(name:"New theme",palette:ThemeStyle.current)}label:{studioRow("New theme","plus")}.buttonStyle(MenuMotionButtonStyle())
                    Button{draft=SavedGameTheme(name:"Profile colors",palette:ThemeStyle.palette("Profile Adaptive"))}label:{studioRow("Copy profile palette","person.crop.circle")}.buttonStyle(MenuMotionButtonStyle())
                    NavigationLink{songExtraction}label:{studioRow("Extract from song","music.note.list")}.buttonStyle(MenuMotionButtonStyle())
                }.disabled(saved.count>=40)
                HStack{Text("MY THEMES").font(.headline.weight(.heavy)).italic();Spacer();Text("\(saved.count)/40").font(.caption).foregroundStyle(.secondary)}.padding(.top,12)
                if saved.isEmpty{Text("Your saved themes will appear here.").font(.caption).foregroundStyle(.secondary)}
                ForEach(saved){item in
                    HStack(spacing:6){
                        Button{theme=item.key}label:{
                            HStack(spacing:10){
                                GameThemePreview(palette:item.palette).frame(width:72,height:54)
                                VStack(alignment:.leading,spacing:4){
                                    Text(item.name).font(.subheadline.bold()).foregroundStyle(.white).lineLimit(2)
                                    HStack(spacing:4){ForEach(0..<3){i in Rectangle().fill([item.palette.accent,item.palette.accentDeep,item.palette.screen][i]).frame(width:13,height:13)}}
                                    if theme==item.key{Text("ACTIVE").font(.caption2.bold()).foregroundStyle(studioAccent)}
                                }
                                Spacer(minLength:0)
                            }
                        }.buttonStyle(MenuMotionButtonStyle())
                        Button{draft=item}label:{SpectrumIcon(symbol:"pencil",size:18).frame(width:44,height:44)}.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Edit "+item.name)
                        Button{deleting=item}label:{SpectrumIcon(symbol:"trash",size:18).frame(width:44,height:44).foregroundStyle(ThemeStyle.miss)}.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Delete "+item.name)
                    }.padding(8).background(SpectrumStyle.surface)
                }
            }.padding(16)
        }.background(SpectrumStyle.base.ignoresSafeArea())
    }
    var body:some View {
        Group {
        if SpectrumStyle.enabled{spectrumStudio}
        else{
        Form {
            Section("Create") {
                Button {
                    draft=SavedGameTheme(name:"New theme",palette:ThemeStyle.current)
                } label:{Label("New theme",systemImage:"plus")}
                Button {
                    draft=SavedGameTheme(name:"Profile colors",palette:ThemeStyle.palette("Profile Adaptive"))
                } label:{Label("Copy profile palette",systemImage:"person.crop.circle")}
                NavigationLink {
                    List {
                        if songs.isEmpty {
                            Text("No songs with artwork yet. Add a cover to a song to extract its colors.").foregroundStyle(.secondary)
                        }
                        ForEach(songs){track in
                            Button {
                                guard let url=Game.displayCoverURL(track) else{return}
                                draft=SavedGameTheme(name:track.displayTitle,palette:ThemeStyle.coverPalette(url))
                            } label:{
                                HStack(spacing:12){
                                    SongArtwork(track:track,size:42)
                                    VStack(alignment:.leading,spacing:3){
                                        Text(track.displayTitle).foregroundStyle(.primary).lineLimit(1)
                                        Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName:"paintpalette").foregroundStyle(.secondary)
                                }
                            }.buttonStyle(.plain)
                        }
                    }.navigationTitle("Extract from song")
                } label:{Label("Extract from song",systemImage:"music.note.list")}
                Text("Extraction uses the existing Adaptive algorithm and preserves its complete palette. No audio analysis or network request is needed.").font(.caption).foregroundStyle(.secondary)
            }.disabled(saved.count>=40)
            Section("Saved themes") {
                if saved.isEmpty {Text("Your saved themes will appear here.").foregroundStyle(.secondary)}
                ForEach(saved){item in
                    HStack(spacing:10){
                        Button{theme=item.key}label:{
                            HStack(spacing:10){
                                GameThemePreview(palette:item.palette).frame(width:62,height:44)
                                Text(item.name).foregroundStyle(.primary).lineLimit(2)
                                Spacer(minLength:2)
                                if theme==item.key{Image(systemName:"checkmark.circle.fill").foregroundStyle(ThemeStyle.accent(theme))}
                            }
                        }.buttonStyle(.plain)
                        Button{draft=item}label:{Image(systemName:"pencil")}.buttonStyle(.borderless).accessibilityLabel("Edit "+item.name)
                        Button{deleting=item}label:{Image(systemName:"trash")}.buttonStyle(.borderless).foregroundStyle(.red).accessibilityLabel("Delete "+item.name)
                    }
                }
                Text("\(saved.count)/40 · Saved on this device").font(.caption).foregroundStyle(.secondary)
            }
        }
        }
        }.navigationTitle(SpectrumStyle.enabled ? "THEME STUDIO":"Theme editor").navigationBarTitleDisplayMode(.inline)
        .sheet(item:$draft){item in
            GameThemeDraftScreen(initial:item){updated,apply in
                var next=saved
                if let index=next.firstIndex(where:{$0.id==updated.id}){next[index]=updated}
                else{next.append(updated)}
                guard ThemeStyle.updateSavedThemes(next) else{return false}
                saved=next
                if apply{theme=updated.key}
                return true
            }
        }
        .alert("Delete theme?",isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),presenting:deleting){item in
            Button("Delete",role:.destructive){
                let next=saved.filter{$0.id != item.id}
                if ThemeStyle.updateSavedThemes(next){saved=next;if theme==item.key{theme="Classic"}}
                else{error="Could not delete the theme."}
                deleting=nil
            }
            Button("Cancel",role:.cancel){deleting=nil}
        }message:{item in Text(item.name+" will be removed from this device.")}
        .alert("Theme editor",isPresented:Binding(get:{!error.isEmpty},set:{if !$0{error=""}})){
            Button("OK",role:.cancel){error=""}
        }message:{Text(error)}
    }
}

private struct GameThemePreview:View {
    let palette:ThemeStyle.Palette
    var body:some View {
        Canvas{ctx,size in
            let rect=CGRect(origin:.zero,size:size)
            ctx.fill(Path(rect),with:.linearGradient(Gradient(colors:palette.background),startPoint:.zero,endPoint:CGPoint(x:size.width,y:size.height)))
            let lane=size.width/4
            for i in 1...3{
                let x=CGFloat(i)*lane
                ctx.fill(Path(CGRect(x:x,y:0,width:1,height:size.height)),with:.color(.white.opacity(0.25)))
            }
            let tile=CGRect(x:lane*0.06,y:size.height*0.42,width:lane*0.88,height:size.height*0.43)
            let hold=CGRect(x:lane*1.06,y:size.height*0.12,width:lane*0.88,height:size.height*0.70)
            let slide=CGRect(x:lane*2.06,y:size.height*0.30,width:lane*0.88,height:size.height*0.52)
            for (r,colors) in [(tile,palette.tile),(hold,palette.hold),(slide,palette.slide)]{
                ctx.fill(Path(r),with:.linearGradient(Gradient(colors:colors),startPoint:CGPoint(x:r.midX,y:r.minY),endPoint:CGPoint(x:r.midX,y:r.maxY)))
            }
        }.clipShape(RoundedRectangle(cornerRadius:SpectrumStyle.enabled ? 0:8)).accessibilityHidden(true)
    }
}

private struct GameThemeDraftScreen:View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft:SavedGameTheme
    @State private var error=false
    let onSave:(SavedGameTheme,Bool)->Bool
    init(initial:SavedGameTheme,onSave:@escaping(SavedGameTheme,Bool)->Bool){
        _draft=State(initialValue:initial);self.onSave=onSave
    }
    private func save(_ apply:Bool){
        draft.name=String(draft.name.trimmingCharacters(in:.whitespacesAndNewlines).prefix(60))
        if onSave(draft,apply){dismiss()}else{error=true}
    }
    private var studioAccent:Color{SpectrumStyle.accent(draft.palette.accent)}
    private var spectrumEditor:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:12){
                Text("EDIT THEME").font(.custom("AvenirNext-Heavy",size:28)).italic()
                GameThemePreview(palette:draft.palette).frame(height:200)
                HStack{Text("Accent").font(.headline).foregroundStyle(draft.palette.accent);Spacer();Text("Menu").font(.headline).foregroundStyle(.white)}
                    .padding(12).background(LinearGradient(colors:draft.palette.menu,startPoint:.leading,endPoint:.trailing))
                TextField("Theme name",text:$draft.name).padding(12).frame(minHeight:44).background(SpectrumStyle.surface)
                Text("PALETTE").font(.headline.weight(.heavy)).italic()
                ForEach(SavedGameTheme.groups.indices,id:\.self){group in
                    DisclosureGroup(SavedGameTheme.groups[group]){
                        VStack(spacing:4){
                            ForEach(draft.colors[group].indices,id:\.self){index in
                                ColorPicker(draft.colors[group].count==1 ? "Color":"Stop \(index+1)",
                                    selection:Binding(get:{SavedGameTheme.decodeColor(draft.colors[group][index])},
                                    set:{draft.colors[group][index]=SavedGameTheme.encodeColor($0)}),supportsOpacity:true)
                                    .padding(8).frame(minHeight:44)
                            }
                        }
                    }.font(.subheadline.bold()).padding(12).background(SpectrumStyle.surface)
                }
                Button{save(true)}label:{SpectrumReadyLabel(title:"SAVE & APPLY",accent:studioAccent,animateOnAppear:false)}
                    .buttonStyle(MenuMotionButtonStyle()).disabled(draft.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                Button{save(false)}label:{Text("Save without applying").font(.subheadline.bold()).frame(maxWidth:.infinity,minHeight:44).background(SpectrumStyle.surface)}
                    .buttonStyle(MenuMotionButtonStyle()).disabled(draft.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }.padding(16)
        }.background(SpectrumStyle.base.ignoresSafeArea()).tint(studioAccent)
    }
    var body:some View {
        NavigationStack {
            Group{
            if SpectrumStyle.enabled{spectrumEditor}
            else{
            Form {
                Section("Preview") {
                    GameThemePreview(palette:draft.palette).frame(height:180)
                    HStack{
                        Text("Accent").font(.headline).foregroundStyle(draft.palette.accent)
                        Spacer()
                        Text("Menu").font(.headline).foregroundStyle(.white)
                    }.padding(12).background(LinearGradient(colors:draft.palette.menu,startPoint:.leading,endPoint:.trailing),in:RoundedRectangle(cornerRadius:8))
                    TextField("Theme name",text:$draft.name)
                }
                Section("Palette") {
                    ForEach(SavedGameTheme.groups.indices,id:\.self){group in
                        DisclosureGroup(SavedGameTheme.groups[group]){
                            ForEach(draft.colors[group].indices,id:\.self){index in
                                ColorPicker(draft.colors[group].count==1 ? "Color":"Stop \(index+1)",
                                    selection:Binding(get:{SavedGameTheme.decodeColor(draft.colors[group][index])},
                                                      set:{draft.colors[group][index]=SavedGameTheme.encodeColor($0)}),
                                    supportsOpacity:true)
                            }
                        }
                    }
                }
                Section {
                    Button("Save & apply"){save(true)}.disabled(draft.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    Button("Save without applying"){save(false)}.disabled(draft.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }
            }
            }.navigationTitle(SpectrumStyle.enabled ? "EDIT THEME":"Edit theme").navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Cancel"){dismiss()}}}
            .alert("Could not save theme",isPresented:$error){Button("OK",role:.cancel){}}
        }
    }
}

struct PlaylistScreen:View {
    @ObservedObject var game:Game
    @Environment(\.dismiss) var dismiss
    @State var name=""
    @State var selected:UUID?
    @State private var deleting:SongPlaylist?
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var accent:Color{SpectrumStyle.accent(ThemeStyle.current.accent)}
    private var orderedTracks:[String:SavedTrack]{Dictionary(game.library.map{($0.fingerprint,$0)},uniquingKeysWith:{first,_ in first})}
    private func tracks(_ list:SongPlaylist)->[SavedTrack]{let lookup=orderedTracks;return list.fingerprints.compactMap{lookup[$0]}}
    private func go(_ id:UUID?){withAnimation(reduced ? nil:.linear(duration:0.58)){selected=id}}
    private func header(_ title:String,back:@escaping()->Void)->some View{
        HStack(spacing:12){
            Button(action:back){SpectrumIcon(symbol:"chevron.left",size:20).frame(width:44,height:44).background(SpectrumStyle.surface)}.buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Back")
            VStack(alignment:.leading,spacing:5){
                Text("MAGIC TILES / SPECTRUM").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
                Text(title).font(.custom("AvenirNext-Heavy",size:28)).italic()
            };Spacer(minLength:0)
        }
    }
    private var spectrumManage:some View{
        ScrollView{
            LazyVStack(alignment:.leading,spacing:8){
                header("PLAYLISTS",back:{dismiss()})
                HStack(spacing:12){
                    VStack(alignment:.leading,spacing:6){
                        Text("MUSIC LIBRARY").font(.caption2.bold()).foregroundStyle(accent)
                        Text("YOUR PLAYLISTS.").font(.custom("AvenirNext-Heavy",size:26)).italic().fixedSize(horizontal:false,vertical:true)
                        Text("\(game.playlists.count) playlists").font(.caption).foregroundStyle(.secondary)
                    };Spacer(minLength:4)
                    SpectrumIcon(symbol:"music.note.list",size:36).foregroundStyle(accent).frame(width:92,height:92).background(SpectrumStyle.surface)
                }.padding(16).background{SpectrumBannerPaint(palette:ThemeStyle.current,number:"")}
                Text("NEW PLAYLIST").font(.headline.weight(.heavy)).italic().padding(.top,10)
                TextField("Playlist name",text:$name).padding(12).frame(minHeight:48).background(SpectrumStyle.surface)
                Button{
                    let n=name.trimmingCharacters(in:.whitespacesAndNewlines)
                    guard !n.isEmpty else{return};let id=game.createPlaylist(n);name="";go(id)
                }label:{SpectrumReadyLabel(title:"CREATE PLAYLIST",accent:accent,animateOnAppear:false)}
                    .buttonStyle(MenuMotionButtonStyle()).disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    .opacity(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? 0.4:1)
                Text("MY PLAYLISTS").font(.headline.weight(.heavy)).italic().padding(.top,10)
                let lookup=orderedTracks
                ForEach(game.playlists){list in
                    HStack(spacing:0){
                        Button{go(list.id)}label:{SpectrumPlaylistRow(playlist:list,tracks:list.fingerprints.compactMap{lookup[$0]},accent:accent)}
                            .buttonStyle(MenuMotionButtonStyle())
                        Button{deleting=list}label:{SpectrumIcon(symbol:"trash",size:18).foregroundStyle(ThemeStyle.miss).frame(width:44,height:64)}
                            .buttonStyle(MenuMotionButtonStyle()).accessibilityLabel("Delete "+list.name)
                    }.background(SpectrumStyle.surface)
                }
                if game.playlists.isEmpty{Text("No playlists yet.").font(.caption).foregroundStyle(.secondary)}
            }.padding(16)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(SpectrumStyle.base.ignoresSafeArea())
    }
    private func spectrumDetail(_ list:SongPlaylist)->some View{
        ScrollView{
            LazyVStack(alignment:.leading,spacing:8){
                header("EDIT PLAYLIST",back:{go(nil)})
                HStack(spacing:12){
                    VStack(alignment:.leading,spacing:6){
                        Text("PLAYLIST").font(.caption2.bold()).foregroundStyle(accent)
                        Text(list.name.uppercased()).font(.custom("AvenirNext-Heavy",size:26)).italic().lineLimit(3)
                    }.frame(maxWidth:.infinity,alignment:.leading)
                    SpectrumPlaylistArtwork(tracks:tracks(list),size:96,palette:ThemeStyle.current)
                }.padding(16).background{SpectrumBannerPaint(palette:ThemeStyle.current,number:"")}
                SpectrumStatsStrip(values:[("TRACKS IN PLAYLIST",String(list.fingerprints.count))])
                Text("MUSIC LIBRARY").font(.headline.weight(.heavy)).italic().padding(.top,8)
                Text("Tap a track to add or remove it from this playlist.").font(.caption).foregroundStyle(.secondary)
                ForEach(game.library){track in
                    let contains=list.fingerprints.contains(track.fingerprint)
                    Button{
                        withAnimation(reduced ? nil:.spring(response:0.28,dampingFraction:0.80)){game.togglePlaylistTrack(list.id,track.fingerprint)}
                    }label:{
                        HStack(spacing:10){
                            SongArtwork(track:track,size:48,cornerRadius:0)
                            VStack(alignment:.leading,spacing:3){
                                Text(track.displayTitle).font(.subheadline.bold()).lineLimit(1).foregroundStyle(.white)
                                Text(track.artist).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                            };Spacer(minLength:4)
                            Image(systemName:contains ? "checkmark":"plus").font(.caption.bold())
                                .foregroundStyle(contains ? SpectrumStyle.ink(accent):accent)
                                .frame(width:30,height:30).background{SpectrumSlant(left:0,right:0.13).fill(contains ? accent:SpectrumStyle.surface)}
                        }.padding(.vertical,5).frame(minHeight:58).contentShape(Rectangle())
                    }.buttonStyle(MenuMotionButtonStyle()).accessibilityAddTraits(contains ? .isSelected:[])
                    Divider()
                }
                Button{go(nil)}label:{SpectrumReadyLabel(title:"DONE",accent:accent,animateOnAppear:false)}.buttonStyle(MenuMotionButtonStyle())
            }.padding(16)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(SpectrumStyle.base.ignoresSafeArea())
    }
    var body:some View {
        if SpectrumStyle.enabled{
            spectrumManage.accessibilityHidden(selected != nil).allowsHitTesting(selected==nil)
                .overlay{
                    if let list=game.playlists.first(where:{$0.id==selected}){
                        spectrumDetail(list).transition(reduced ? .identity:.spectrumPageSweep(accent:accent))
                    }
                }
                .alert("Delete playlist?",isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),presenting:deleting){list in
                    Button("Delete",role:.destructive){game.removePlaylist(list.id);if selected==list.id{go(nil)};deleting=nil}
                    Button("Cancel",role:.cancel){deleting=nil}
                }message:{list in Text(list.name+" will be removed. Songs stay in your library.")}
        }else{legacyBody}
    }
    private var legacyBody:some View {
        NavigationStack {
            List {
                Section("New playlist") {
                    TextField("Playlist name",text:$name)
                    Button("Create"){let n=name.trimmingCharacters(in:.whitespacesAndNewlines); if !n.isEmpty { selected=game.createPlaylist(n); name="" }}.disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
                Section("Playlists") {
                    ForEach(game.playlists){ list in
                        Button { selected=list.id } label: { HStack{Text(list.name);Spacer();Text("\(list.fingerprints.count)").foregroundStyle(.secondary);if selected==list.id{Image(systemName:"checkmark")}} }
                    }.onDelete{ offsets in for i in offsets.sorted(by:>) { game.removePlaylist(game.playlists[i].id) } }
                }
                if let list=game.playlists.first(where:{$0.id==selected}) {
                    Section(list.name+" · tap to add or remove") {
                        ForEach(game.library){ track in
                            Button {game.togglePlaylistTrack(list.id,track.fingerprint)} label:{
                                HStack{VStack(alignment:.leading){Text(track.displayTitle);Text(track.artist).font(.caption).foregroundStyle(.secondary)};Spacer();Image(systemName:list.fingerprints.contains(track.fingerprint) ? "checkmark.circle.fill":"circle")}
                            }
                        }
                    }
                }
            }.tint(ThemeStyle.current.accent).navigationTitle("Playlists").toolbar{ToolbarItem(placement:.confirmationAction){Button("Done"){dismiss()}}}
        }
    }
}
struct ResultsDetail:View {
    let record:PlayRecord
    var body:some View {
        VStack(spacing:8) {
            if SpectrumStyle.enabled{
                VStack(alignment:.leading,spacing:6){
                    Text("SESSION / "+record.mode.uppercased()).font(.caption2.weight(.heavy)).tracking(1).foregroundStyle(.secondary)
                    Text(record.title.uppercased()).font(.custom("AvenirNext-Heavy",size:22)).italic().lineLimit(2)
                    Text((record.engine.flatMap{ChartEngine(rawValue:$0)}?.title ?? "LEGACY").uppercased()+(record.custom ? " / CUSTOM":""))
                        .font(.caption2.weight(.heavy)).tracking(0.7).foregroundStyle(SpectrumStyle.accent(ThemeStyle.accent(GamePreferences.theme)))
                }.frame(maxWidth:.infinity,alignment:.leading)
            }else{
                Text(record.title).font(.headline).lineLimit(2).multilineTextAlignment(.center)
                Text(record.mode.uppercased()+" · "+(record.engine.flatMap{ChartEngine(rawValue:$0)}?.title ?? "LEGACY")+(record.custom ? " · CUSTOM":"")).font(.caption.bold()).foregroundStyle(ThemeStyle.accent(GamePreferences.theme)).padding(.horizontal,12).padding(.vertical,5).background(ThemeStyle.accent(GamePreferences.theme).opacity(0.15),in:RoundedRectangle(cornerRadius:6))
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
            Text(String(format:"%.2f× max speed · %.0f s",record.maxRate,record.seconds)).font(.caption)
            if record.timingCount>0 { Text(String(format:"Mean timing %+.0f ms",record.timingSum/Double(record.timingCount))).font(.caption).foregroundStyle(.secondary) }
        }.padding(16)
    }
    var metricDivider:some View{Rectangle().fill(.white.opacity(0.13)).frame(width:1,height:35)}
    func metric(_ label:String,_ value:Int,_ color:Color)->some View {
        VStack{Text("\(value)").font(.headline.monospacedDigit());Text(label).font(.system(size:9,weight:.bold)).foregroundStyle(color)}.frame(maxWidth:.infinity)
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
                        Text("LAST "+String(min(records.count,50))).font(.caption2.weight(.heavy)).foregroundStyle(.secondary)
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
                Text("LAST "+String(records.count)).font(.caption2.weight(.heavy)).foregroundStyle(.secondary)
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
                        Text(totals[i].0).font(.caption2.weight(.heavy)).foregroundStyle(totals[i].2).frame(width:58,alignment:.leading)
                        GeometryReader{geo in
                            ZStack(alignment:.leading){
                                Rectangle().fill(SpectrumStyle.base)
                                Rectangle().fill(totals[i].2)
                                    .frame(width:geo.size.width*CGFloat(Double(totals[i].1)/Double(peak)))
                            }
                        }.frame(height:7)
                        Text(totals[i].1.formatted()).font(.caption.weight(.bold)).monospacedDigit()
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
                    Text(rec.date.formatted(date:.abbreviated,time:.shortened)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth:.infinity,alignment:.leading)
                VStack(alignment:.trailing,spacing:4){
                    Text(rec.score.formatted()).font(.system(size:20,weight:.heavy)).italic().monospacedDigit().foregroundStyle(.white)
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
                        Text(SpectrumStyle.enabled ? "RECENT ACCURACY":"Recent accuracy").font(.title3.weight(.heavy)).modifier(SpectrumConditionalItalic(enabled:SpectrumStyle.enabled))
                        Chart(Array(records.prefix(30)).reversed()) { rec in
                            LineMark(x:.value("Date",rec.date),y:.value("Accuracy",rec.accuracy)).foregroundStyle(SpectrumStyle.enabled ? ink:Color.white)
                            PointMark(x:.value("Date",rec.date),y:.value("Accuracy",rec.accuracy)).foregroundStyle(SpectrumStyle.enabled ? ink:Color.white)
                        }.chartYScale(domain:0...100).frame(height:150).padding(14).modifier(SpectrumPanelStyle())
                        Text(SpectrumStyle.enabled ? "JUDGMENTS":"Judgments").font(.title3.weight(.heavy)).modifier(SpectrumConditionalItalic(enabled:SpectrumStyle.enabled))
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
                                            Text(rec.date.formatted(date:.abbreviated,time:.shortened)).font(.caption2).foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength:3)
                                        Text(String(format:"%.1f%%",rec.accuracy)).font(.subheadline.bold()).monospacedDigit().foregroundStyle(ThemeStyle.accent(GamePreferences.theme))
                                        Rectangle().fill(.white.opacity(0.15)).frame(width:1,height:25)
                                        Text(rec.score.formatted()).font(.subheadline.bold()).monospacedDigit().foregroundStyle(ThemeStyle.medal)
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
        VStack(spacing:5){Text(value).font(.title2.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75);Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)}.frame(maxWidth:.infinity)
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
struct MapFile:FileDocument {
    static var readableContentTypes:[UTType]{[.json]}
    var data:Data
    init(data:Data=Data()){self.data=data}
    init(configuration:ReadConfiguration)throws{guard let bytes=configuration.file.regularFileContents else{throw CocoaError(.fileReadCorruptFile)};data=bytes}
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:data)}
}
struct EngineArtwork:View {
    let engine:ChartEngine
    private static let blue=UIImage(data:Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAKAAAACgBAMAAAB54XoeAAAAJFBMVEX///////3+///6+/41Ye8DOewBOe0BOewBOesAOe4BJ64AAADPkgt5AAAGe0lEQVR42u1aXW/bVBh+fOyJG9Y4TYW4IKln525OGppyWYmVcokEqPwB/gR3XPNf1o0fQJkKHReIJPXsbkMwu24spAqW2M2kaULNMRetEzfJsX08gwriXDlfT5738zznQ/gC7EFLX1JwDpL46VlTKRSQeOAeUvLHMoo1GQgKBiRusYBhmRQLWGsV7kOhYEChcIaFA4bXnmHRpYeZbqNO3ndzAs4M57UZXh3iNNG7RQCKwlfR46uPx/mCQq592gj/vcQmBZdy8c0hOQ/75wUzFPyClQOoUrQP5YIBg2InelotusGWzIKDEgrFMuyfF1wpwqBWcGIHxepDWuWXh8k+LFnjYk0+5I9JIqCXIybJDPk9mAhIdXNWbygLHzMz9Gdea63YH7hthTfK3mktzpC0ekJ7+rLZJes9LkA6Hl2hZ/fa5bcmL9/Qlgc9bezyMFy7H8tC1RbvrLSWp29sB53Kt6LiZgf0eqtT8aY6G5U7A2Nr+vG4W7+JgTmHKLEtHtA4Xn2tS27FlZhqkw87mEOUslisOhs7A0Od+YJKu3XAmkFkAno/rfUm8djY6ZL5LCGqXVdgZWNI9V+G0e/sjZ2uuvBbqq3VMXKyALrUiFzYlOoMPEAd18N7LSO9UqhoN6PfWCtVlV269nsfWEqG0tOty78lztZmP6E+1e5Wg6QDenuNyOCNLTNRj6jWTlywLAZ09IPL1iVaK70UfVM90ryUoFBxL8qZxo3NUVoHrOoDGIkM+/rBMCL4qZneU480K5Ehbd6dEHy7p6Z36apsTyiShW3BusQTjzazqHpiTimSRRGxoxA3to1MirOmNlpMQNp+EOWgaG1mW3YQTzNZPqTiN/tR62/cMNRMgKjKduAuZEi9Z4NoLiKWlnVdRKwKWciQevruRGQqy41RRkBU9f1FPnQ8fdeayIWlFTMrHsjRZmueoaO9ed+czJ3E+iwzQWBc+X4W0EG74/SmHV2pBBxLS6V0PHTjgA40ee+5EWuWS5U+x7KHHC1RAJCi/q3JHX9gKlM8kctiYFzpA4C0HgAoA53guSHGtcdqhU92KaWvAUB6IAPwEfo9rA/jMyKtmFwLPXLUhAFIjgxgbABt/4r2IWKJVxpWjgFINgAQrRTM7uycfD7iw6ve3gcgqQBA7XmXcCUNAOBsbehOozw7+JIGAMgJldnTKLG4XQgsB2zlIAjNES9e9fZ3bIZhK8cKQAjZgDXJ5Ac8aypMQJl/2QjiQWYB5ooJIAcsQAH8RzNAWOkzTRbyEKy1BBZgqOQBhMDMw1o5yLUR2GD9TBb7eVaiZ+w8lHOZ7EEmxa2UL3gQRoqGORGDYk2G2Gd1G/5eAwChzEgbIafByjm79HINKgvXfWOcVcvhtWH4P+DfByhcG4bhP+bDnJlNgnBxtwlzOtFldhvMbW5mK+WgaB+Oa4sBafUs7yxFCp1SwDY53zy6ypz1gnEecUNvMvOwHy7lomi6rEnKyFd5AnMVkKtU+uchu/TyZLYwqDE3JHMmosyWcznyhlaDgOnDkZRD3ZRMymR4YuQLckKUTfDmtvdH1WUyzBWVccLyFmTAH5NRkADoHja5Y/LIBURmkirC2WwTE8rlybM/l1cnT0I/gSEdv+Cuk6XEeZlwnupRfWQkAp4c8rVt13eBBB8irL18JXP4cPRr6TRFigwon8VBirbxDnk2MtzQSDEZYXM4Y3OSySOrdJqmvkbPmxwWX55viEm7JqeVq2fqCQz7j8PjVH1IGyc0cx1HEUw8UreEjzJuSvbPo9P3RLE01g8yEhQm5xHJ6svaa2aa/Pq3o/OItKsd+kEWL1LlXiObaKcv9tYzUPSeTQimCU5bv5+ei7Qx8WD6ZTwLWtouE/V6sQsWqeq8JX0yTZ2zKfbxJOXdxu70FC79uqCFlenJ3lI5PsFdDKd1N37NR0ydvFcPpZfliT2vJiMyuPLDj7WAZ1VHmtIO8zgY1DvvyHGVkcoQ4e+/BdtPyiw8/eGfT8EFiFB7zEJ0Xui71hCcgPDVn/3tlyfzc5ajvbNr1gJuQPhrj/x67ekMScdvHz00azOVlO2WqdnsYOX9LmKxuThymsPLunYnrV67vB0OXUC9uF6ryR3f7s/hZd8M0GzxXXlDhg+HKIKMTjDsiVX3NXYX1CVDbJVRVgEnDMKgO3PkxL9dQW6N3cvLv2EP0ELntfc/yC15cEFKk33GyQ7vXsDllREH/97xF5q5U57zCzB8AAAAAElFTkSuQmCC") ?? Data())
    private static let red=UIImage(data:Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAKAAAACgBAMAAAB54XoeAAAAJFBMVEX////+///+/f3t4+OgTU3ABAT4AQHsAQHoAQFqAQFbAAAAAAA9mpB0AAADk0lEQVR42u2az2rbQBDGP610LTitDz0pW9Gz68R+gBK75xbyMH2CQqG0T5L0Hur4EOgtNsaHBAoVi0qhFBSrOaWtterBViTb+rfyFBSiPa3w+sc3O6vVzM5qr5HR/A8Sio1l/qqboAWiwamB1ApBDdwXxECNVd1kcqCGe2cyOVBX3hyMnFfPuvLiz1bYkaIc0LNXn+2yCrVwV+i4cSlsL+wFYyVg0GyHwDeIiIy9Dbs3L6WSUyb3dx3WwBpYA2tgDayBdwNo8cQwpyyQcVu0o8dnNrNKBEsxQbboNCME6zx0J0yWB1q23m9rv2J/7Pr6iJmiJJDb3d5GMNpvuFMuSgG52OQB6PrYIBrF7E3kAXof0xJeZmk8QO+3mLJCJlN5gN6HJxQVmk97WXlCT3A1IPt2mB2l9xwlk5ns5ozoute2gkLZfJ43pG/zPGAsCdUPcydFjxudYnKUPukF1lXXjTydrPBBBHxVZOXHJCYDj1QzxhbPBM6nqvt0JDEJ6J8qn1BFEpOAY2WBMYkJwPlQ/QgtkrgJ9I+5KPG1O0hbh/7AkSV4YE6KwsG0FA/60uZ14KepiXJt6ZZVoH8yNkVJoJGg0B9MeFkeYPJ1p5x/dbbgoXO2Cjx3J8zcgrfc85bA0cyfwLK34UFveQIw3u0BwZUALGlju3bwEYAhR4vYbGscoDkADDAOG9vTABimAAwKaWFrcEEbEh8I4hhbY9RA6ixAb5GnFZwY2KBW2HGqnppp1EDdpDa5waue3jYqn4DvC2KgRm4yq09FqueUGlg9YFDPYQWdIomB48p/9bzKO8Uj/ur51OFcUPmFPaIO57z/YLJB6uSppFUYUDslkMTAIScGesTp7dwhnsNAEgOHnBh4LWiBc0G8OYxMYqBDrHBhMSFwYTHdbuOfSVqF0iT+BAyJN9h5eFpNpfC2HmEQC6RSGBVMDGKBRApjFZ1c4HEhgSKWjyY2ayfsuc1DLxrduO3OYi/JEXKB8eDnRTtnyEm8YpLiFMZvXykMcoDnKxWYAjdnuZFZzZy/X6lIFKhUXru/rYxd5vTnDGrAgH2f81TeesmpSC014Jd/eSrP9JSB8HYvb6xk3mRXQB0Ib/ciaR6TSk7FgPD4xY8/j9fXy+cv6/oULlxbNtt/FF+RKSWn4je4mSnY3o6+YI6C2RhWUuFE5Uq4JQXYkwYAVyyetgQCVnjL2Uq97qx8aZ3xjLvTd6L9A/bHEq7ME3n6AAAAAElFTkSuQmCC") ?? Data())
    var body:some View {
        Group {
            if engine == .phonon {
                if let url=Bundle.main.url(forResource:"PhononIcon",withExtension:"jpg"),
                   let icon=UIImage(contentsOfFile:url.path){
                    Image(uiImage:icon).resizable().scaledToFit()
                }
            }else if let image=(engine == .classic ? Self.blue:Self.red) {
                Image(uiImage:image).resizable().scaledToFit()
            }else{
                RoundedRectangle(cornerRadius:12).fill(engine == .classic ? Color.blue:Color.red)
                    .overlay{Text(engine == .classic ? "I":"II").font(.largeTitle.bold()).foregroundStyle(.white)}
            }
        }.accessibilityHidden(true)
    }
}
