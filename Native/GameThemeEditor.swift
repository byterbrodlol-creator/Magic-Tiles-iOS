import SwiftUI
import UIKit
import AVFoundation
import UniformTypeIdentifiers
import Charts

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
            Text(L10n.text(title)).font(.subheadline.bold()).foregroundStyle(.white)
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
                Text("THEME STUDIO").font(L10n.font("AvenirNext-Heavy", size: 28)).italic()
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
                Text(L10n.format("%lld/40 · Saved on this device", Int64(saved.count))).font(.caption).foregroundStyle(.secondary)
            }
        }
        }
        }.navigationTitle(SpectrumStyle.enabled ? L10n.text("THEME STUDIO"):L10n.text("Theme editor")).navigationBarTitleDisplayMode(.inline)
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
        .alert(L10n.text("Delete theme?"),isPresented:Binding(get:{deleting != nil},set:{if !$0{deleting=nil}}),presenting:deleting){item in
            Button("Delete",role:.destructive){
                let next=saved.filter{$0.id != item.id}
                if ThemeStyle.updateSavedThemes(next){saved=next;if theme==item.key{theme="Classic"}}
                else{error="Could not delete the theme."}
                deleting=nil
            }
            Button("Cancel",role:.cancel){deleting=nil}
        }message:{item in Text(L10n.format("%@ will be removed from this device.", item.name))}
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
                Text("EDIT THEME").font(L10n.font("AvenirNext-Heavy", size: 28)).italic()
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
            }.navigationTitle(SpectrumStyle.enabled ? L10n.text("EDIT THEME"):L10n.text("Edit theme")).navigationBarTitleDisplayMode(.inline)
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("Cancel"){dismiss()}}}
            .alert("Could not save theme",isPresented:$error){Button("OK",role:.cancel){}}
        }
    }
}
