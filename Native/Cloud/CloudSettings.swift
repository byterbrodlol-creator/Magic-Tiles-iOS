import SwiftUI
import UniformTypeIdentifiers

extension CloudKind {
    var configured: Bool {
        if self == .mega { return MegaConfiguration.available }
        return !oauth || (try? CloudOAuth(self,write:false)) != nil
    }
    var logo: String? {
        switch self {
        case .google: return "CloudGoogle"
        case .yandex: return "CloudYandex"
        case .nextcloud: return "CloudNextcloud"
        case .dropbox: return "CloudDropbox"
        case .mega: return "CloudMega"
        default: return nil
        }
    }
    var symbol: String {
        switch self {
        case .iCloud: return "icloud.fill"
        case .dav: return "externaldrive.connected.to.line.below.fill"
        case .s3: return "shippingbox.fill"
        case .files: return "folder.fill"
        default: return "cloud.fill"
        }
    }
}

struct CloudPageView<Content: View>: View {
    @Environment(\.musicAppearance) private var skin
    let title: String
    let accent: Color
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing:0) {
            if SpectrumStyle.enabled && !skin.apple {
                SpectrumPageHeader(title:title,accent:accent,back:{ dismiss() })
            }
            ScrollView {
                LazyVStack(alignment:.leading,spacing:10) { content() }
                    .frame(maxWidth:620).padding(16).frame(maxWidth:.infinity)
            }
        }
        .background(SpectrumStyle.base.ignoresSafeArea())
        .foregroundStyle(.white).tint(accent).preferredColorScheme(.dark)
        .toggleStyle(SpectrumToggleStyle(accent:accent))
        .navigationTitle(L10n.text(title)).navigationBarTitleDisplayMode(.inline)
        .toolbar(SpectrumStyle.enabled && !skin.apple ? .hidden : .visible,for:.navigationBar)
        .scrollDismissesKeyboard(.interactively)
    }
}

struct CloudHeading: View {
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View {
        Text(L10n.text(key).uppercased()).font(.caption.bold()).tracking(1.2)
            .foregroundStyle(.secondary).padding(.top,10)
    }
}

struct CloudRow: View {
    @Environment(\.musicAppearance) private var skin
    let title: String
    let accent: Color
    var symbol = "icloud"
    var detail = ""
    var logo: String?
    var busy = false
    var arrow = true
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        HStack(spacing:12) {
            if let logo {
                Image(logo).renderingMode(.original).resizable().scaledToFit()
                    .frame(width:26,height:26).frame(width:34,height:34).background(Color.white)
            } else {
                Image(systemName:symbol).font(.system(size:20,weight:.semibold)).foregroundStyle(accent)
                    .frame(width:34,height:34)
            }
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.system(size:15,weight:.semibold)).lineLimit(2).foregroundStyle(.white)
                if !detail.isEmpty { Text(detail).font(.caption).lineLimit(3).foregroundStyle(.white.opacity(0.7)) }
            }.frame(maxWidth:.infinity,alignment:.leading)
            if busy {
                if reduced { Image(systemName:"arrow.triangle.2.circlepath").foregroundStyle(accent) }
                else { ProgressView().tint(accent) }
            } else if arrow {
                SpectrumIcon(symbol:"chevron.right",size:14).foregroundStyle(.white.opacity(0.7))
            }
        }.padding(.horizontal,12).padding(.vertical,6).frame(minHeight:58)
            .musicPanel(skin).contentShape(Rectangle())
    }
}

struct CloudAction: View {
    let key: String
    let accent: Color
    var icon: String = "plus"
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action:action) {
            Label(L10n.text(key),systemImage:icon)
                .font(.subheadline.bold()).padding(.horizontal,12).frame(maxWidth:.infinity,minHeight:48)
                .foregroundStyle(SpectrumStyle.ink(accent))
                .background(SpectrumSlant(left:0,right:0.22).fill(accent))
        }.buttonStyle(MenuMotionButtonStyle()).opacity(enabled ? 1:0.45)
    }
}

@MainActor struct CloudSettings: View {
    @ObservedObject var game: Game
    let accent: Color
    @ObservedObject private var manager = CloudAccountManager.shared
    @AppStorage("MT.cloud") private var cloud = false

    var body: some View {
        CloudHeading("iCloud progress")
        Toggle(L10n.text("Sync progress"),isOn:$cloud)
            .onChange(of:cloud) { enabled in if enabled { game.syncProgress() } }
        Button(L10n.text("Sync now")) { game.syncProgress() }.frame(minHeight:44).disabled(!cloud)
        Text(L10n.text(game.cloudStatus)).font(.caption)
        Text(L10n.text("Cloud progress explanation")).font(.caption).foregroundStyle(.secondary)
        CloudHeading("Music storage")
        ForEach(CloudKind.allCases) { kind in
            let accounts = manager.accounts.filter { $0.kind == kind }
            NavigationLink {
                CloudServicePage(kind:kind,game:game,accent:accent)
            } label: {
                CloudRow(title:L10n.text(kind.rawValue),accent:accent,symbol:kind.symbol,
                         detail:!kind.configured ? L10n.text("Cloud setup required") :
                            (accounts.isEmpty ? L10n.text("Cloud not connected") : L10n.format("Cloud accounts %lld",Int64(accounts.count))),
                         logo:kind.logo,busy:accounts.contains { manager.scanning.contains($0.id) })
            }.buttonStyle(MenuMotionButtonStyle())
        }
        CloudHeading("Cloud management")
        NavigationLink { CloudCachePage(game:game,accent:accent) } label: {
            CloudRow(title:L10n.text("Streaming and cache"),accent:accent,symbol:"externaldrive")
        }.buttonStyle(MenuMotionButtonStyle())
        NavigationLink { CloudBackupPage(game:game,accent:accent) } label: {
            CloudRow(title:L10n.text("Cloud backups"),accent:accent,symbol:"arrow.up.doc")
        }.buttonStyle(MenuMotionButtonStyle())
        NavigationLink { CloudRestorePage(game:game,accent:accent) } label: {
            CloudRow(title:L10n.text("Cloud restore"),accent:accent,symbol:"arrow.counterclockwise")
        }.buttonStyle(MenuMotionButtonStyle())
        NavigationLink {
            CloudPageView(title:"Cloud activity",accent:accent) {
                if manager.logs.isEmpty { Text(L10n.text("Cloud no activity")).foregroundStyle(.secondary) }
                ForEach(manager.logs) { log in
                    CloudRow(title:log.name,accent:log.success ? accent : ThemeStyle.warning,
                             symbol:log.success ? "checkmark" : "exclamationmark.triangle",
                             detail:log.date.formatted() + " · " + L10n.text(log.message),arrow:false)
                }
            }
        } label: {
            CloudRow(title:L10n.text("Cloud activity"),accent:accent,symbol:"clock.arrow.circlepath")
        }.buttonStyle(MenuMotionButtonStyle())
    }
}

@MainActor private struct CloudServicePage: View {
    let kind: CloudKind
    @ObservedObject var game: Game
    let accent: Color
    @ObservedObject private var manager = CloudAccountManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var draftID = UUID()

    var body: some View {
        let slots = manager.accounts.filter { $0.kind == kind }
        CloudPageView(title:kind.rawValue,accent:accent) {
            if !kind.configured {
                Text(L10n.text(kind == .mega ? "Cloud MEGA setup" : "Cloud OAuth setup")).font(.subheadline)
                if kind.oauth || kind == .mega {
                    NavigationLink {
                        // Reuse the Files list and picker; merely navigating creates no slot.
                        CloudServicePage(kind:.files,game:game,accent:accent)
                    } label: {
                        CloudRow(title:L10n.text("Cloud browse Files fallback"),accent:accent,symbol:"folder")
                    }.buttonStyle(MenuMotionButtonStyle())
                    Text(L10n.text("Cloud Files fallback detail")).font(.footnote).foregroundStyle(.secondary)
                }
            }
            if kind.system { Text(L10n.text("Cloud system access")).font(.footnote).foregroundStyle(.secondary) }
            ForEach(slots) { slot in
                let state = !kind.configured ? "Cloud setup required" :
                    (slot.enabled ? (manager.status[slot.id] ?? "Cloud configured") : "Cloud paused")
                let count = L10n.count("%lld tracks",manager.counts[slot.id] ?? 0)
                NavigationLink { CloudSlotEditor(value:slot,accent:accent) } label: {
                    CloudRow(title:slot.name,accent:accent,symbol:"person.crop.square",
                             detail:[slot.address,count,L10n.text(state)].filter { !$0.isEmpty }.joined(separator:" · "),
                             busy:manager.scanning.contains(slot.id))
                }.buttonStyle(MenuMotionButtonStyle())
                    .transition(reduced ? .opacity : .move(edge:.leading).combined(with:.opacity))
            }
            if !slots.isEmpty {
                NavigationLink { CloudStoragePage(game:game,accent:accent,kind:kind) } label: {
                    CloudRow(title:L10n.text("Cloud track storage"),accent:accent,symbol:"externaldrive")
                }.buttonStyle(MenuMotionButtonStyle())
            }
            if kind.configured {
                NavigationLink {
                    CloudSlotEditor(value:CloudAccount(id:draftID,kind:kind,name:L10n.text(kind.rawValue)),accent:accent)
                } label: {
                    CloudRow(title:L10n.text("Cloud add account"),accent:accent,symbol:"plus",arrow:false)
                }.buttonStyle(MenuMotionButtonStyle())
            }
        }
        .onAppear { if manager.account(draftID) != nil { draftID = UUID() } }
        .animation(reduced ? nil : SpectrumStyle.selection,value:slots.map(\.id))
    }
}
