import ImageIO
import SwiftUI
import UIKit
import QuartzCore
import UIKit.UIGestureRecognizerSubclass

private final class SpectrumPlaylistMosaicCache {
    static let shared=SpectrumPlaylistMosaicCache()
    let cache=NSCache<NSString,UIImage>()
    private init(){cache.countLimit=48;cache.totalCostLimit=16*1024*1024}
}
struct SpectrumPlaylistArtwork:View {
    let tracks:[SavedTrack]
    let size:CGFloat
    let palette:ThemeStyle.Palette
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var mosaic:UIImage?
    @State private var renderedKey=""
    @State private var revision=0
    private var urls:[URL?]{tracks.map{Game.displayCoverURL($0)}}
    private var key:String {
        let c=[palette.accent,palette.accentDeep,palette.panel].flatMap{SpectrumStyle.components($0)}.map{String(Int(($0*255).rounded()))}.joined(separator:",")
        let fingerprints = tracks.map(\.fingerprint).joined(separator: "|")
        let coverPaths = urls.map { $0?.path ?? "-" }.joined(separator: "|")
        return [fingerprints, coverPaths, c, String(revision)].joined(separator: "|")
    }
    private func artwork(_ index:Int,_ side:CGFloat)->some View{
        SongArtwork(track:tracks[index],size:side,cornerRadius:0)
    }
    @ViewBuilder private func smallArtwork(_ index:Int,_ side:CGFloat)->some View{
        if tracks.count==2{
            if index==0{artwork(0,side)}
            else if index==3{artwork(1,side)}
            else if index==1{Rectangle().fill(palette.accent).frame(width:side,height:side)}
            else{Rectangle().fill(palette.accentDeep).frame(width:side,height:side)}
        }else if index<tracks.count{artwork(index,side)}
        else{Rectangle().fill(palette.accent).frame(width:side,height:side)}
    }
    var body:some View{
        let renderKey=key
        ZStack{
            SpectrumStyle.surface
            switch tracks.count{
            case 0:
                SpectrumIcon(symbol:"music.note.list",size:min(size*0.42,36)).foregroundStyle(SpectrumStyle.accent(palette.accent))
            case 1:
                artwork(0,size)
            case 2...4:
                let side=(size-1)/2
                VStack(spacing:1){
                    HStack(spacing:1){smallArtwork(0,side);smallArtwork(1,side)}
                    HStack(spacing:1){smallArtwork(2,side);smallArtwork(3,side)}
                }
            default:
                if let image=(renderedKey==renderKey ? mosaic:nil) ?? SpectrumPlaylistMosaicCache.shared.cache.object(forKey:renderKey as NSString){
                    Image(uiImage:image).resizable().scaledToFill()
                        .transition(.opacity)
                }else{SpectrumIcon(symbol:"music.note.list",size:min(size*0.42,36)).foregroundStyle(SpectrumStyle.accent(palette.accent))}
            }
        }.frame(width:size,height:size).clipped()
            .animation(reduced ? nil:.spring(response:0.30,dampingFraction:0.80),value:tracks.count)
            .accessibilityHidden(true)
            .task(id:renderKey){
                guard tracks.count>4 else{mosaic=nil;renderedKey="";return}
                if let cached=SpectrumPlaylistMosaicCache.shared.cache.object(forKey:renderKey as NSString){mosaic=cached;renderedKey=renderKey;return}
                let sources=urls
                let shades=[UIColor(palette.accent),UIColor(palette.accentDeep),UIColor(palette.panel)]
                let worker=Task.detached(priority:.utility){()->UIImage? in
                    let n=max(1,Int(ceil(sqrt(Double(sources.count)))))
                    let side:CGFloat=384
                    let cell=side/CGFloat(n)
                    let format=UIGraphicsImageRendererFormat();format.scale=1;format.opaque=true
                    let image=UIGraphicsImageRenderer(size:CGSize(width:side,height:side),format:format).image{renderer in
                        shades[2].setFill();renderer.fill(CGRect(x:0,y:0,width:side,height:side))
                        for i in 0..<(n*n){
                            if Task.isCancelled{break}
                            let x=CGFloat(i%n)*cell,y=CGFloat(i/n)*cell
                            let rect=CGRect(x:x,y:y,width:cell,height:cell)
                            autoreleasepool{
                                if i<sources.count,let url=sources[i],let source=CGImageSourceCreateWithURL(url as CFURL,nil),
                                   let thumb=CGImageSourceCreateThumbnailAtIndex(source,0,[
                                     kCGImageSourceCreateThumbnailFromImageAlways:true,
                                     kCGImageSourceCreateThumbnailWithTransform:true,
                                     kCGImageSourceThumbnailMaxPixelSize:max(2,Int(ceil(cell*2)))
                                   ] as CFDictionary){
                                    let image=UIImage(cgImage:thumb)
                                    let factor=max(rect.width/max(1,image.size.width),rect.height/max(1,image.size.height))
                                    let w=image.size.width*factor,h=image.size.height*factor
                                    renderer.cgContext.saveGState();renderer.cgContext.clip(to:rect)
                                    image.draw(in:CGRect(x:rect.midX-w/2,y:rect.midY-h/2,width:w,height:h))
                                    renderer.cgContext.restoreGState()
                                }else{shades[i%2].setFill();renderer.fill(rect)}
                            }
                        }
                    }
                    guard !Task.isCancelled else{return nil}
                    SpectrumPlaylistMosaicCache.shared.cache.setObject(image,forKey:renderKey as NSString,cost:384*384*4)
                    return image
                }
                let result=await withTaskCancellationHandler(operation:{await worker.value},onCancel:{worker.cancel()})
                guard !Task.isCancelled else{return}
                withAnimation(reduced ? nil:.easeOut(duration:0.25)){mosaic=result;renderedKey=renderKey}
            }
            .onReceive(NotificationCenter.default.publisher(for:CoverCache.changed)){event in
                if let path=event.object as? String,urls.contains(where:{$0?.path==path}){
                    // Invalidate all cached composites on a cover edit, not on normal scrolling.
                    SpectrumPlaylistMosaicCache.shared.cache.removeAllObjects();revision+=1
                }
            }
    }
}
struct SpectrumPlaylistRow:View {
    let playlist:SongPlaylist
    let tracks:[SavedTrack]
    let accent:Color
    var selected=false
    var added:Bool?=nil
    var body:some View{
        HStack(spacing:10){
            SpectrumPlaylistArtwork(tracks:tracks,size:62,palette:ThemeStyle.current)
            VStack(alignment:.leading,spacing:4){
                Text(playlist.name).font(.headline.weight(.heavy)).italic().lineLimit(2).foregroundStyle(.white)
                Text(L10n.count("%lld tracks", playlist.fingerprints.count)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength:4)
            if let added{
                Image(systemName:added ? "checkmark":"plus").font(.system(size:14,weight:.bold))
                    .foregroundStyle(added ? SpectrumStyle.ink(accent):accent)
                    .frame(width:30,height:30)
                    .background(added ? accent:SpectrumStyle.base)
            }else{
                SpectrumIcon(symbol:"chevron.right",size:16).foregroundStyle(accent)
            }
        }.padding(10).frame(minHeight:82).background(SpectrumStyle.surface)
            .overlay(alignment:.leading){if selected{Rectangle().fill(accent).frame(width:3)}}
            .contentShape(Rectangle())
    }
}


// SPECTRUM shared slider — continuous drag, step snapping and VoiceOver.
