import SwiftUI
import UIKit
import ImageIO

final class CoverCache {
    static let shared=CoverCache()
    static let changed=Notification.Name("MT.cover.changed")
    private let cache=NSCache<NSString,UIImage>()
    private init(){cache.countLimit=100;cache.totalCostLimit=32*1024*1024}
    func cached(_ url:URL)->UIImage?{cache.object(forKey:url.path as NSString)}
    func image(_ url:URL)->UIImage?{
        if let value=cached(url){return value}
        guard let source=CGImageSourceCreateWithURL(url as CFURL,nil),
              let image=CGImageSourceCreateThumbnailAtIndex(source,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceShouldCacheImmediately:true,
                kCGImageSourceThumbnailMaxPixelSize:320
              ] as CFDictionary) else{return nil}
        let value=UIImage(cgImage:image)
        cache.setObject(value,forKey:url.path as NSString,cost:image.bytesPerRow*image.height)
        return value
    }
    func invalidate(_ url:URL){
        cache.removeObject(forKey:url.path as NSString)
        DispatchQueue.main.async{NotificationCenter.default.post(name:Self.changed,object:url.path)}
    }
    static func jpeg(_ data:Data)->Data? {
        guard let source=CGImageSourceCreateWithData(data as CFData,nil),
              let image=CGImageSourceCreateThumbnailAtIndex(source,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:600
              ] as CFDictionary) else{return nil}
        return UIImage(cgImage:image).jpegData(compressionQuality:0.87)
    }
}
struct SongArtwork:View {
    let track:SavedTrack
    let size:CGFloat
    var cornerRadius:CGFloat=12
    var compactScrolling=false
    var offlineIcon=false
    @AppStorage("MT.theme") private var theme="Classic"
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var displayed:UIImage?
    @State private var loadedPath:String?
    @State private var revision=0
    var body:some View {
        let url=SongLibrary.displayCoverURL(track)
        let path=url?.path
        let image=(loadedPath==path ? displayed:nil) ?? url.flatMap{CoverCache.shared.cached($0)}
        ZStack {
            RoundedRectangle(cornerRadius:cornerRadius).fill(LinearGradient(colors:[ThemeStyle.accent(theme).opacity(0.48),ThemeStyle.card(theme)],startPoint:.topLeading,endPoint:.bottomTrailing))
            if offlineIcon { OfflineGlyph("music.note", size: 22).foregroundStyle(.white).opacity(image == nil ? 1 : 0) }
            else { Image(systemName:"music.note").font(.system(size:22,weight:.semibold)).foregroundStyle(.white).opacity(image==nil ? 1:0) }
            if let image=image{
                Image(uiImage:image).resizable().scaledToFill()
                    .transition(.opacity.combined(with:.scale(scale:0.97)))
            }
        }.frame(width:size,height:size).clipShape(RoundedRectangle(cornerRadius:cornerRadius))
        .task(id:(path ?? "")+"#"+String(revision)){
            guard let url=url else{displayed=nil;loadedPath=nil;return}
            if let cached=CoverCache.shared.cached(url){
                loadedPath=url.path;displayed=cached
                return
            }
            let next=await Task.detached(priority:.utility){CoverCache.shared.image(url)}.value
            guard !Task.isCancelled else{return}
            if compactScrolling || reduced{
                var transaction=Transaction(animation:nil)
                transaction.disablesAnimations=true
                withTransaction(transaction){loadedPath=url.path;displayed=next}
            }else{
                withAnimation(.easeOut(duration:0.23)){loadedPath=url.path;displayed=next}
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:CoverCache.changed)){event in
            if (event.object as? String)==path{displayed=nil;loadedPath=nil;revision+=1}
        }
    }
}
