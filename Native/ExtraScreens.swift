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
    var openFirstExperience:(()->Void)?=nil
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
    @AppStorage(InterfaceLanguage.storageKey) private var interfaceLanguage = InterfaceLanguage.system
    @State private var timing=false
    @State private var playlists=false

    private var spectrumSettings:Bool{interfaceStyle != "Legacy"}
    private var menuAccent:Color{game.menuPalette(for:theme).accent}
    private var spectrumInk:Color{SpectrumStyle.accent(menuAccent)}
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
                        SettingsCategoryLabel(symbol:"paintpalette",title:"Appearance",detail:"Themes, backgrounds and particles",tint:menuAccent)
                    }
                    NavigationLink { lyricsSettings } label: {
                        SettingsCategoryLabel(symbol:"text.quote",title:"Lyrics",detail:"Animation, typography and highlights",tint:menuAccent)
                    }
                }
                Section("Gameplay") {
                    NavigationLink { gameplaySettings } label: {
                        SettingsCategoryLabel(symbol:"square.grid.3x3.fill",title:"Gameplay",detail:L10n.format("%@ engine and hit feedback", engineSummary),tint:menuAccent)
                    }
                    NavigationLink { audioSettings } label: {
                        SettingsCategoryLabel(symbol:"speaker.wave.2",title:"Audio & haptics",detail:"Volume, vibration and calibration",tint:menuAccent)
                    }
                    Button { playlists=true } label: {
                        SettingsCategoryLabel(symbol:"music.note.list",title:"Library",detail:"Manage playlists and saved music",tint:menuAccent)
                    }
                    .foregroundStyle(.primary)
                }
                Section("System") {
                    languagePicker
                    NavigationLink { performanceSettings } label: {
                        SettingsCategoryLabel(symbol:"speedometer",title:"Performance",detail:fps==0 ? "Automatic frame rate":L10n.format("%lld FPS", Int64(fps)),tint:menuAccent)
                    }
                    NavigationLink { cloudSettings } label: {
                        SettingsCategoryLabel(symbol:"icloud",title:"iCloud",detail:cloudSummary,tint:menuAccent)
                    }
                }
                Section(L10n.text("onboard.help")) {
                    NavigationLink { FirstExperienceHelp(accent:spectrumInk,replaySetup:openFirstExperience).navigationTitle(L10n.text("onboard.help")) } label: { Text(L10n.text("onboard.help")) }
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
        .tint(menuAccent)
        .sheet(isPresented:$timing){TimingCalibrationView()}
        .sheet(isPresented:$playlists){PlaylistScreen(game:game)}
    }

    private var languagePicker: some View {
        Picker("Interface language", selection: $interfaceLanguage) {
            ForEach(InterfaceLanguage.allCases) { language in
                Text(language.label).tag(language)
            }
        }
        .pickerStyle(.menu)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func spectrumCategory(_ symbol:String,_ title:String,_ detail:String)->some View{
        HStack(spacing:12){
            Rectangle().fill(spectrumInk).frame(width:2,height:34)
            SpectrumIcon(symbol:symbol,size:21).foregroundStyle(spectrumInk).frame(width:30)
            VStack(alignment:.leading,spacing:4){
                Text(L10n.text(title)).font(.system(size:15,weight:.semibold)).foregroundStyle(.white)
                Text(L10n.text(detail)).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }.frame(maxWidth:.infinity,alignment:.leading)
            SpectrumIcon(symbol:"chevron.right",size:14).foregroundStyle(.secondary)
        }.padding(.horizontal,12).frame(minHeight:58).background(SpectrumStyle.surface).contentShape(Rectangle())
    }
    private func spectrumDestination<V:View>(_ symbol:String,_ title:String,_ detail:String,@ViewBuilder destination:()->V)->some View{
        NavigationLink{SpectrumSettingsDestination(title:title,game:game,content:destination())}label:{
            spectrumCategory(symbol,title,detail)
        }.buttonStyle(MenuMotionButtonStyle())
    }
    private func spectrumSection(_ title:String)->some View{
        Text(L10n.text(title)).font(.caption2.bold()).tracking(1.3).foregroundStyle(.secondary).padding(.top,8)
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
                spectrumDestination("paintpalette","Appearance","Themes, backgrounds and particles"){appearanceSettings}.experienceTip("appearance")
                spectrumDestination("text.quote","Lyrics","Animation, typography and highlights"){lyricsSettings}.experienceTip("lyricmode")
                spectrumSection("GAMEPLAY")
                spectrumDestination("square.grid.3x3.fill","Gameplay",L10n.format("%@ engine and hit feedback", engineSummary)){gameplaySettings}
                spectrumDestination("speaker.wave.2","Audio & haptics","Volume, vibration and calibration"){audioSettings}.experienceTip("audio")
                Button{playlists=true}label:{spectrumCategory("music.note.list","Library","Manage playlists and saved music")}.buttonStyle(MenuMotionButtonStyle()).experienceTip("library")
                spectrumSection("SYSTEM")
                languagePicker.padding(12).background(SpectrumStyle.surface).experienceTip("language")
                spectrumDestination("speedometer","Performance",fps==0 ? "Automatic frame rate":L10n.format("%lld FPS", Int64(fps))){performanceSettings}.experienceTip("performance")
                spectrumDestination("icloud","iCloud",cloudSummary){cloudSettings}.experienceTip("cloud")
                spectrumSection("onboard.help")
                spectrumDestination("questionmark.circle","onboard.help","onboard.help.detail"){FirstExperienceHelp(accent:spectrumInk,replaySetup:openFirstExperience)}
            }.padding(16)
        }.background(SpectrumStyle.base).modifier(FirstExperienceSpotlight(accent:spectrumInk))
    }
    @ViewBuilder private func settingsForm<Content:View>(@ViewBuilder content:()->Content)->some View {
        if spectrumSettings{
            ScrollView(showsIndicators:false){VStack(alignment:.leading,spacing:12){content()}.padding(16).frame(maxWidth:620).frame(maxWidth:.infinity)}
                .background(SpectrumStyle.base.ignoresSafeArea()).toggleStyle(SpectrumToggleStyle(accent:spectrumInk)).modifier(FirstExperienceSpotlight(accent:spectrumInk))
        }else{Form{content()}}
    }
    @ViewBuilder private func settingsSection<Content:View>(_ title:String,@ViewBuilder content:()->Content)->some View {
        if spectrumSettings{
            VStack(alignment:.leading,spacing:8){
                Text(L10n.text(title).uppercased()).font(.headline.weight(.heavy)).italic().foregroundStyle(.white).padding(.top,5)
                VStack(alignment:.leading,spacing:10){content()}.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(SpectrumStyle.surface)
            }
        }else{Section(L10n.text(title)){content()}}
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
                            // Choice components animate their own geometry; do not animate the entire palette in separate navigation trees.
                            theme=name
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
                                    Text(L10n.theme(name)).font(.caption.weight(.medium)).lineLimit(1)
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
                }.experienceTip("themeStudio")
                Text("Adaptive follows the song cover. Profile Adaptive follows your saved profile colors. Save a song palette in Theme editor to keep it permanently.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            settingsSection("Background & particles") {
                VStack(alignment:.leading,spacing:8) {
                    LabeledContent("Particle density",value:L10n.format("%lld%%", Int64(Int(particles*100))))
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
                                        .strokeBorder(!spectrumSettings && particlePreset==preset ? menuAccent:Color.clear,lineWidth:2)
                                }
                                if spectrumSettings{
                                    SpectrumSettingCaption(title:preset,selected:particlePreset==preset,accent:spectrumInk)
                                }else{
                                HStack(spacing:4) {
                                    Text(L10n.text(preset)).font(.caption.weight(.medium))
                                    if particlePreset==preset {
                                        Image(systemName:"checkmark.circle.fill").font(.caption2).foregroundStyle(menuAccent)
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
                Toggle("Beat-reactive background",isOn:$beatPulse).experienceTip("beat")
                Toggle("Beat-reactive color",isOn:Binding(get:{beatReactiveColor},set:{value in
                    withAnimation(reduceMotion ? nil:.spring(response:0.32,dampingFraction:0.88)){beatReactiveColor=value}
                }))
                if beatReactiveColor {
                    VStack(alignment:.leading,spacing:8) {
                        LabeledContent("Color sensitivity",value:L10n.format("%lld%%", Int64(Int((ColorSensitivity.unit(colorSensitivity)*100).rounded()))))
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
                                                    .strokeBorder(!spectrumSettings && lyricStyle==style ? menuAccent:Color.clear,lineWidth:2)
                                            }
                                if spectrumSettings{
                                    SpectrumSettingCaption(title:style,selected:lyricStyle==style,accent:spectrumInk)
                                }else{
                                        HStack(spacing:4) {
                                            Text(L10n.text(style)).font(.caption.weight(.medium))
                                            if lyricStyle==style {
                                                Image(systemName:"checkmark.circle.fill").font(.caption2).foregroundStyle(menuAccent)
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
                    Toggle("Semantic highlighting",isOn:$semanticHighlighting).experienceTip("highlights")
                    Text("Meaningful words use the current theme's accent colors. English and Russian; offline.")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Color words",isOn:$colorWords)
                    Text("Color names blend with the theme. Highlights are more vivid than ordinary lyrics; rainbow uses three slowly moving neighboring hues.")
                        .font(.caption).foregroundStyle(.secondary)
                    if semanticHighlighting || colorWords {
                        SemanticHighlightPreview(theme:theme).frame(height:44)
                        if semanticHighlighting {
                            Text(game.lyricTicker.map{L10n.count("%lld highlighted words in this song.", $0.semanticWordCount)} ?? L10n.text("Import a song with lyrics to see its highlights."))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text("Lyrics stay behind the tiles and disappear during instrumental passages.")
                        .font(.caption).foregroundStyle(.secondary)
                    VStack(alignment:.leading,spacing:7) {
                        LabeledContent("Lyrics visibility",value:L10n.format("%lld%%", Int64(Int(lyricOpacity*100/0.22))))
                        SpectrumValueSlider(value:$lyricOpacity,bounds:0.05...0.22,step:0.01,accent:spectrumInk,label:"Lyrics visibility")
                    }
                    Text(game.lyricTicker?.wordTimingSummary ?? L10n.text("No lyrics. Find or recognize them in Edit song."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if lyricWave && lyricStyle=="Kinetic" {
                settingsSection("Kinetic typography") {
                    Picker("Transition",selection:Binding(get:{KineticTransition.normalizedSelection(kineticTransition)},set:{kineticTransition=$0})) {
                        ForEach(KineticTransition.choices,id:\.self){name in Text(L10n.text(name)).tag(name)}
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
                        ForEach(CinematicEffect.choices,id:\.self){name in Text(L10n.text(name)).tag(name)}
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
                                            if !spectrumSettings{RoundedRectangle(cornerRadius:16).strokeBorder(game.chartEngine==engine ? menuAccent:Color.clear,lineWidth:2)}
                                        }
                                        .frame(maxWidth:.infinity)
                                    if spectrumSettings{SpectrumSettingCaption(title:engine.rawValue,selected:game.chartEngine==engine,accent:spectrumInk,large:true)}
                                }.modifier(SpectrumSettingsCardModifier(selected:game.chartEngine==engine,accent:spectrumInk,spectrum:spectrumSettings))
                            }
                            .buttonStyle(MenuMotionButtonStyle())
                            .disabled(game.loading || game.playing)
                            .accessibilityLabel(L10n.text(engine.rawValue))
                            .accessibilityAddTraits(game.chartEngine==engine ? .isSelected:[])
                            if !spectrumSettings{Text(L10n.text(engine.rawValue)).font(.subheadline.weight(.semibold)).lineLimit(2)}
                            Text(L10n.text(engine.description)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        }
                        .frame(maxWidth:.infinity,alignment:.leading)
                    }
                }
                .padding(.vertical,6)
                Text(game.customActive ? L10n.text("Custom map is active. The selected engine applies to automatic maps.") : L10n.text("Changing engine regenerates automatic maps without deleting songs, records or custom maps."))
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
                        ForEach(["White","Theme","Blue","Green","Violet","Gold","Judgment"],id:\.self){name in Text(L10n.text(name)).tag(name)}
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
                    LabeledContent("Music volume",value:L10n.format("%lld%%", Int64(Int(volume*100))))
                    SpectrumValueSlider(value:$volume,bounds:0...1,accent:spectrumInk,label:"Music volume")
                }
                VStack(alignment:.leading,spacing:8) {
                    LabeledContent("Vibration",value:L10n.format("%lld%%", Int64(Int(vibration*100))))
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
                Text(L10n.text(game.cloudStatus)).font(.caption)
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
                Text(L10n.text(title)).font(.body.weight(.medium)).foregroundStyle(.primary)
                Text(L10n.text(detail)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            .frame(maxWidth:.infinity,alignment:.leading)
            .padding(.vertical,4)
        }
        .contentShape(Rectangle())
    }
}
// Editing happens in a draft. Cancel does not change the active theme.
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
                Text(L10n.text(title)).font(L10n.font("AvenirNext-Heavy", size: 28)).italic()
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
                        Text("YOUR PLAYLISTS.").font(L10n.font("AvenirNext-Heavy", size: 26)).italic().fixedSize(horizontal:false,vertical:true)
                        Text(L10n.count("%lld playlists", game.playlists.count)).font(.caption).foregroundStyle(.secondary)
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
                        Text(list.name.uppercased()).font(L10n.font("AvenirNext-Heavy", size: 26)).italic().lineLimit(3)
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
                .alert(L10n.text("Delete playlist?"),isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),presenting:deleting){list in
                    Button("Delete",role:.destructive){game.removePlaylist(list.id);if selected==list.id{go(nil)};deleting=nil}
                    Button("Cancel",role:.cancel){deleting=nil}
                }message:{list in Text(L10n.format("%@ will be removed. Songs stay in your library.", list.name))}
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
                    Section(list.name+L10n.text(" · tap to add or remove")) {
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
struct MapFile:FileDocument {
    static var readableContentTypes:[UTType]{[.json]}
    var data:Data
    init(data:Data=Data()){self.data=data}
    init(configuration:ReadConfiguration)throws{guard let bytes=configuration.file.regularFileContents else{throw CocoaError(.fileReadCorruptFile)};data=bytes}
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:data)}
}
struct EngineArtwork:View {
    let engine:ChartEngine
    private static let blue=UIImage(data:Data(base64Encoded:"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") ?? Data())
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
