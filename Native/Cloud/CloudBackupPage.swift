import SwiftUI
import UniformTypeIdentifiers

private struct CloudExportPicker: UIViewControllerRepresentable {
    let source: URL
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting:[source],asCopy:true)
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}

@MainActor private struct CloudJobStatus: View {
    @ObservedObject var backup = CloudBackupManager.shared
    let accent: Color
    var body: some View {
        if backup.busy || !backup.message.isEmpty {
            HStack(spacing:12) {
                if backup.busy { ProgressView().tint(accent) }
                Text(L10n.text(backup.message)).font(.footnote.weight(.medium)).frame(maxWidth:.infinity,alignment:.leading)
                if backup.busy {
                    Button(action:backup.cancel) { Image(systemName:"xmark").frame(width:44,height:44) }
                        .accessibilityLabel(L10n.text("Cancel"))
                }
            }.padding(.horizontal,12).frame(minHeight:52).background(SpectrumStyle.surface)
        }
    }
}

@MainActor struct CloudBackupPage: View {
    let game: Game
    let accent: Color
    @ObservedObject private var backup = CloudBackupManager.shared
    @ObservedObject private var manager = CloudAccountManager.shared
    @AppStorage(CloudBackupManager.autoKey) private var automatic = false
    @AppStorage(CloudBackupManager.statsKey) private var statistics = false
    @AppStorage(CloudBackupManager.audioKey) private var audio = false
    private var targets: [CloudAccount] { manager.accounts.filter { $0.enabled && $0.backup } }
    private var sync: [CloudAccount] { manager.accounts.filter { $0.enabled && $0.sync } }

    var body: some View {
        CloudPageView(title:"Cloud backups",accent:accent) {
            CloudJobStatus(accent:accent)
            CloudHeading("Spectrum Backup")
            Text(L10n.text("Cloud backup description")).font(.footnote).foregroundStyle(.secondary)
            Toggle(L10n.text("Cloud statistics"),isOn:$statistics)
            Toggle(L10n.text("Cloud local audio"),isOn:$audio)
            Toggle(L10n.text("Cloud automatic backup"),isOn:$automatic)
                .onChange(of:automatic) { enabled in if enabled { backup.changed() } }
            Text(L10n.text("Cloud auto explanation")).font(.footnote).foregroundStyle(.secondary)
            CloudAction(key:"Cloud export",accent:accent,icon:"square.and.arrow.up") { backup.backup(exporting:true) }
                .disabled(backup.busy)
            CloudHeading("Cloud destinations")
            if targets.isEmpty { Text(L10n.text("Cloud local only")).font(.footnote).foregroundStyle(.secondary) }
            ForEach(targets) { item in
                CloudRow(title:item.name,accent:accent,symbol:item.kind.symbol,
                         detail:L10n.text(item.kind.rawValue),logo:item.kind.logo,arrow:false)
            }
            CloudAction(key:"Cloud save now",accent:accent,icon:"icloud.and.arrow.up") { backup.backup(exporting:false) }
                .disabled(backup.busy)
            CloudHeading("Cloud device sync")
            Text(L10n.text("Cloud sync explanation")).font(.footnote).foregroundStyle(.secondary)
            ForEach(sync) { slot in
                CloudRow(title:slot.name,accent:accent,symbol:"arrow.triangle.2.circlepath",detail:L10n.text(slot.kind.rawValue),arrow:false)
            }
            CloudAction(key:"Sync now",accent:accent,icon:"arrow.triangle.2.circlepath",action:backup.synchronize)
                .disabled(sync.isEmpty || backup.busy)
        }
        .onAppear { backup.attach(game) }
        .sheet(item:$backup.export) { item in CloudExportPicker(source:item.url) }
    }
}

@MainActor struct CloudRestorePage: View {
    let game: Game
    let accent: Color
    var initial: CloudVersion?
    @ObservedObject private var backup = CloudBackupManager.shared
    @ObservedObject private var manager = CloudAccountManager.shared
    @State private var options = CloudRestoreOptions()
    @State private var chosen: CloudVersion?
    @State private var asking = false
    @State private var importing = false
    @State private var source: UUID?
    private var slot: CloudAccount? { source.flatMap { manager.account($0) } }

    var body: some View {
        CloudPageView(title:"Cloud restore",accent:accent) {
            CloudJobStatus(accent:accent)
            CloudAction(key:"Cloud import",accent:accent,icon:"square.and.arrow.down") { importing = true }
                .disabled(backup.busy)
            if let chosen {
                Text(chosen.name).font(.footnote.bold()).foregroundStyle(accent).lineLimit(3)
            }
            SpectrumSegments(labels:["Cloud merge","Cloud replace"],icons:[],selected:options.replace ? 1 : 0,
                             accent:accent,height:52) { index in options.replace = index == 1 }
            Text(L10n.text(options.replace ? "Cloud safety copy" : "Cloud merge explanation"))
                .font(.footnote).foregroundStyle(.secondary)
            ForEach(CloudCategory.allCases) { group in
                Toggle(L10n.text(group.rawValue),isOn:Binding(
                    get:{ options.categories.contains(group) },
                    set:{ value in
                        if value { options.categories.insert(group) }
                        else { options.categories.remove(group) }
                    }))
            }
            CloudAction(key:"Cloud restore",accent:accent,icon:"arrow.counterclockwise") { asking = true }
                .disabled(chosen == nil || options.categories.isEmpty || backup.busy)
            CloudHeading("Cloud versions")
            Menu {
                Button(L10n.text("Cloud on device")) { source = nil; backup.list(nil) }
                ForEach(manager.accounts.filter(\.enabled)) { item in
                    Button(item.name) { source = item.id; backup.list(item) }
                }
            } label: {
                CloudRow(title:slot?.name ?? L10n.text("Cloud on device"),accent:accent,symbol:"externaldrive")
            }.disabled(backup.busy)
            if backup.versions.isEmpty && !backup.busy {
                Text(L10n.text("Cloud no versions")).font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(backup.versions) { version in
                Button { chosen = version } label: {
                    CloudRow(title:version.name,accent:accent,symbol:chosen?.id == version.id ? "checkmark" : "doc",
                             detail:version.account?.name ?? L10n.text("Cloud on device"),arrow:false)
                }.buttonStyle(MenuMotionButtonStyle())
            }
        }
        .onAppear { backup.attach(game); chosen = initial; backup.list(slot) }
        .fileImporter(isPresented:$importing,allowedContentTypes:[UTType(exportedAs:"com.byterbrod.magictiles.spectrum")]) { result in
            if case .success(let url) = result { chosen = CloudVersion(name:url.lastPathComponent,local:url) }
        }
        .confirmationDialog(L10n.text(options.replace ? "Cloud replace confirm" : "Cloud merge confirm"),isPresented:$asking,titleVisibility:.visible) {
            Button(L10n.text("Cloud restore"),role:options.replace ? .destructive : nil) {
                if let chosen { backup.restore(chosen,options:options) }
            }
        }
    }
}
