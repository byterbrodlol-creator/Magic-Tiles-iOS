import SwiftUI
import UIKit
import UniformTypeIdentifiers

private enum SpectrumRecoveryFormat:String,CaseIterable,Identifiable{
    case txt="TXT",pdf="PDF",png="PNG"
    var id:String{rawValue}
    var detail:String{switch self{case .txt:return "Text file";case .pdf:return "Document";case .png:return "Image"}}
    var type:UTType{switch self{case .txt:return .plainText;case .pdf:return .pdf;case .png:return .png}}
    var symbol:String{self == .png ? "photo":"doc.text"}
}
private struct SpectrumRecoveryDocument:FileDocument{
    static var readableContentTypes:[UTType]{[.plainText,.pdf,.png]}
    var data:Data
    init(data:Data){self.data=data}
    init(configuration:ReadConfiguration)throws{
        guard let data=configuration.file.regularFileContents else{throw CocoaError(.fileReadCorruptFile)}
        self.data=data
    }
    func fileWrapper(configuration:WriteConfiguration)throws->FileWrapper{FileWrapper(regularFileWithContents:data)}
}
private enum SpectrumRecoveryExport{
    static func text(_ codes:[String],username:String)->String{
        "MAGIC TILES — RECOVERY CODES\n@"+username+"\n\n"+codes.joined(separator:"\n")+"\n\nEach code works once. Keep these private.\n"
    }
    @MainActor static func data(_ format:SpectrumRecoveryFormat,codes:[String],username:String)throws->Data{
        let content=text(codes,username:username)
        if format == .txt{return Data(content.utf8)}
        let font=UIFont.monospacedSystemFont(ofSize:14,weight:.medium)
        let attributes:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:UIColor.black]
        let paragraphs=content.components(separatedBy:"\n")
        // PDF paginates without truncating; PNG expands to fit all issued codes.
        let width:CGFloat=612,margin:CGFloat=36,line:CGFloat=22
        func draw(_ lines:ArraySlice<String>,at startY:CGFloat){
            for (i,value) in lines.enumerated(){
                (value as NSString).draw(at:CGPoint(x:margin,y:startY+CGFloat(i)*line),withAttributes:attributes)
            }
        }
        if format == .pdf{
            let bounds=CGRect(x:0,y:0,width:width,height:792)
            return UIGraphicsPDFRenderer(bounds:bounds).pdfData{ctx in
                let rows=max(1,Int((bounds.height-margin*2)/line))
                for start in stride(from:0,to:paragraphs.count,by:rows){
                    ctx.beginPage()
                    UIColor.white.setFill();ctx.cgContext.fill(bounds)
                    draw(paragraphs[start..<min(start+rows,paragraphs.count)],at:margin)
                }
            }
        }
        let bounds=CGRect(x:0,y:0,width:width,height:max(180,margin*2+CGFloat(paragraphs.count)*line))
        let config=UIGraphicsImageRendererFormat();config.scale=2;config.opaque=true
        let image=UIGraphicsImageRenderer(size:bounds.size,format:config).image{ctx in
            UIColor.white.setFill();ctx.fill(bounds)
            draw(paragraphs[...],at:margin)
        }
        guard let bytes=image.pngData() else{throw CocoaError(.fileWriteUnknown)}
        return bytes
    }
}
struct SpectrumRecoveryCodesScreen:View{
    let codes:[String]
    let username:String
    let accent:Color
    let created:Bool
    let finish:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var format:SpectrumRecoveryFormat = .pdf
    @State private var acknowledged=false
    @State private var exporting=false
    @State private var document:SpectrumRecoveryDocument?
    @State private var message=""
    @State private var error=false
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:12){
                Text("MAGIC TILES / SPECTRUM").font(.caption2.bold()).tracking(1).foregroundStyle(.secondary)
                Text("RECOVERY CODES").font(L10n.font("AvenirNext-Heavy", size: 29)).italic()
                HStack(alignment:.top,spacing:10){
                    SpectrumIcon(symbol:"checkmark.shield",size:22).foregroundStyle(accent)
                    VStack(alignment:.leading,spacing:5){
                        Text(created ? L10n.text("Account created"):L10n.text("Recovery codes issued")).font(.subheadline.bold())
                        Text("Save your recovery codes now. Each code works only once.").font(.caption).foregroundStyle(.secondary)
                    };Spacer(minLength:0)
                }.padding(12).background(SpectrumStyle.surface).overlay(alignment:.leading){Rectangle().fill(accent).frame(width:2)}
                LazyVGrid(columns:[GridItem(.adaptive(minimum:135),spacing:6)],spacing:6){
                    ForEach(Array(codes.enumerated()),id:\.offset){entry in
                        HStack(spacing:6){
                            Text(String(format:"%02d",entry.offset+1)).font(.caption2).foregroundStyle(.secondary)
                            Text(entry.element).font(.system(.caption,design:.monospaced).weight(.semibold))
                                .lineLimit(2).minimumScaleFactor(0.65).textSelection(.enabled).privacySensitive()
                            Spacer(minLength:0)
                        }.padding(8).frame(minHeight:44).background(SpectrumStyle.base)
                    }
                }.padding(8).background(SpectrumStyle.surface)
                Text("SAVE YOUR CODES").font(.headline.weight(.heavy)).italic().padding(.top,6)
                HStack(spacing:8){
                    ForEach(SpectrumRecoveryFormat.allCases){item in
                        Button{format=item}label:{
                            VStack(spacing:7){
                                SpectrumIcon(symbol:item.symbol,size:28).foregroundStyle(accent).frame(height:34)
                                SpectrumSettingCaption(title:item.rawValue,selected:format==item,accent:accent,large:true)
                                Text(item.detail).font(.caption2).foregroundStyle(.secondary)
                            }.padding(.vertical,6).frame(maxWidth:.infinity)
                                .modifier(SpectrumSettingsChoice(selected:format==item,accent:accent))
                        }.buttonStyle(MenuMotionButtonStyle()).disabled(exporting)
                            .accessibilityAddTraits(format==item ? .isSelected:[])
                    }
                }
                Button{
                    // Local-only pasteboard, short expiry, no Universal Clipboard transfer.
                    UIPasteboard.general.setItems([[UTType.plainText.identifier:codes.joined(separator:"\n")]],
                        options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(120)])
                    error=false;message="Codes copied. Clipboard expires in two minutes."
                }label:{
                    HStack{SpectrumIcon(symbol:"doc.on.doc",size:18);Text("Copy all codes").font(.subheadline.bold());Spacer()}
                        .foregroundStyle(.white).padding(12).frame(minHeight:44).background(SpectrumStyle.surface)
                }.buttonStyle(MenuMotionButtonStyle()).disabled(codes.isEmpty)
                Button{
                    do{
                        document=SpectrumRecoveryDocument(data:try SpectrumRecoveryExport.data(format,codes:codes,username:username))
                        message="";error=false;exporting=true
                    }catch{self.error=true;message="Could not create the file."}
                }label:{SpectrumReadyLabel(title:L10n.text("SAVE AS ")+format.rawValue,accent:accent,animateOnAppear:false)}
                    .buttonStyle(MenuMotionButtonStyle()).disabled(exporting || codes.isEmpty)
                if !message.isEmpty{Text(L10n.notice(message)).font(.caption).foregroundStyle(error ? ThemeStyle.miss:.secondary)}
                Button{
                    withAnimation(reduced ? nil:.spring(response:0.26,dampingFraction:0.73)){acknowledged.toggle()}
                }label:{
                    HStack(spacing:10){
                        ZStack{
                            Rectangle().fill(acknowledged ? accent:SpectrumStyle.surface)
                            Rectangle().strokeBorder(acknowledged ? accent:.white.opacity(0.3))
                            Image(systemName:"checkmark").font(.caption.bold()).foregroundStyle(SpectrumStyle.ink(accent))
                                .opacity(acknowledged ? 1:0).scaleEffect(acknowledged ? 1:0.6)
                        }.frame(width:24,height:24)
                        Text("I have saved my recovery codes").font(.subheadline.weight(.medium))
                        Spacer(minLength:0)
                    }.foregroundStyle(.white).frame(minHeight:44).contentShape(Rectangle())
                }.buttonStyle(MenuMotionButtonStyle()).accessibilityAddTraits(acknowledged ? .isSelected:[])
                Button(action:finish){SpectrumReadyLabel(title:"CONTINUE",accent:accent,animateOnAppear:false)}
                    .buttonStyle(MenuMotionButtonStyle()).disabled(!acknowledged || exporting)
                    .opacity(acknowledged && !exporting ? 1:0.4)
                Text("Keep the exported file private. It contains recovery credentials in plain text.").font(.caption).foregroundStyle(.secondary)
            }.padding(16).frame(maxWidth:580).frame(maxWidth:.infinity,alignment:.center)
        }.background(SpectrumStyle.base.ignoresSafeArea()).preferredColorScheme(.dark)
        .fileExporter(isPresented:$exporting,document:document,contentType:format.type,defaultFilename:"MagicTiles-Recovery"){result in
            document=nil
            switch result{
            case .success:error=false;message="Recovery file saved."
            case .failure(let failure):
                if (failure as NSError).code == NSUserCancelledError{message="";error=false}
                else{error=true;message="Could not save the recovery file."}
            }
        }
        .onChange(of:exporting){active in if !active{document=nil}}
        .onChange(of:codes){_ in acknowledged=false;document=nil;message=""}
    }
}
