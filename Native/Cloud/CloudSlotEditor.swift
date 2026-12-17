import SwiftUI
import AuthenticationServices
import UniformTypeIdentifiers

@MainActor struct CloudSlotEditor: View {
    @State var value: CloudAccount
    let accent: Color
    @ObservedObject private var manager = CloudAccountManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var login = ""
    @State private var secret = ""
    @State private var code = ""
    @State private var connection: Task<Void,Never>?
    private var busy: Bool { connection != nil }
    @State private var notice = ""
    @State private var picking = false
    @State private var disconnect = false
    @State private var replaceBookmark: CloudFolder?
    @State private var write = false
    @State private var confirmWrite = false
    @State private var editingCredentials = false
    private var kind: CloudKind { value.kind }
    private var saved: Bool { manager.account(value.id) != nil }
    private var scanning: Bool { manager.scanning.contains(value.id) }
    private var canSave: Bool {
        !busy && value.hasSafeAddress && !value.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
    }

    @ViewBuilder private var editor: some View {
        Group {
            CloudHeading("Cloud account")
            input("Cloud account name",$value.name)
            if kind.server {
                input(kind == .s3 ? "Cloud S3 URL" : "Cloud DAV URL",$value.address)
                    .keyboardType(.URL).disabled(saved)
                if kind == .s3 { input("Cloud region",$value.region).disabled(saved) }
                if kind == .nextcloud { hint("Cloud Nextcloud example") }
            } else if !kind.system {
                input("Cloud email",$value.address).keyboardType(.emailAddress).disabled(saved && !value.address.isEmpty)
            }
            if saved {
                CloudAction(key:"Cloud save name",accent:accent,icon:"checkmark") { manager.save(value) }
                    .disabled(!canSave)
                Toggle(L10n.text("Cloud enabled"),isOn:binding(\.enabled,scan:true))
                    .disabled(!kind.configured && !value.enabled)
            }
            if !kind.configured { hint("Cloud setup required") }
            else if !kind.system && (value.enabled || !saved) { authentication }
            if saved {
                folders
                if kind.configured { syncControls }
                CloudAction(key:"Cloud disconnect",accent:ThemeStyle.warning,icon:"trash") { disconnect = true }
            } else if kind.system {
                hint("Cloud system access")
                CloudAction(key:"Cloud add folder",accent:accent,icon:"folder.badge.plus") { picking = true }.disabled(!canSave)
            }
            if !notice.isEmpty { Text(L10n.text(notice)).font(.footnote.bold()).foregroundStyle(accent) }
        }.disabled(busy)
    }

    var body: some View {
        CloudPageView(title:kind.rawValue,accent:accent) {
            editor
            if busy {
                HStack {
                    ProgressView().tint(accent)
                    Spacer()
                    Button(L10n.text("Cancel")) { connection?.cancel() }.frame(minHeight:44)
                }
            }
        }
        .onDisappear { connection?.cancel() }
        .task(id:value.enabled) {
            guard saved, kind.configured else { return }
            if kind.system { write = value.backup || value.sync; return }
            guard value.enabled else {
                write = false
                editingCredentials = false
                login = ""
                secret = ""
                code = ""
                return
            }
            let auth = try? await CloudAuthManager.shared.credentials(value)
            guard !Task.isCancelled, !busy else { return }
            write = auth?.write == true
            login = auth?.login ?? ""
            editingCredentials = auth == nil
        }
        .fileImporter(isPresented:$picking,allowedContentTypes:[.folder]) { result in
            if case .success(let url) = result { choose(url) }
        }
        .confirmationDialog(L10n.text("Cloud disconnect confirm"),isPresented:$disconnect,titleVisibility:.visible) {
            Button(L10n.text("Cloud disconnect"),role:.destructive) {
                connection?.cancel()
                manager.remove(value)
                dismiss()
            }
        }
        .confirmationDialog(L10n.text("Cloud write confirm"),isPresented:$confirmWrite,titleVisibility:.visible) {
            Button(L10n.text("Cloud grant write")) {
                if kind.system { write = true } else { authorize(allowWrite:true) }
            }
        }
    }

    private func binding(_ key: WritableKeyPath<CloudAccount,Bool>, scan: Bool = false) -> Binding<Bool> {
        Binding(get:{ value[keyPath:key] },set:{ new in
            value[keyPath:key] = new
            manager.save(value,rescan:scan)
        })
    }

    @ViewBuilder private var authentication: some View {
        if saved && !editingCredentials {
            Button(L10n.text("Cloud reconnect")) { editingCredentials = true }.frame(minHeight:44)
        } else {
            if kind.server { input(kind == .s3 ? "Cloud access key" : "Cloud user",$login) }
            if kind.server || kind == .mega {
                SecureField(L10n.text(kind == .s3 ? "Cloud secret key" : "Cloud password"),text:$secret)
                    .textContentType(.password).padding(12).background(SpectrumStyle.surface)
                if kind == .mega { input("Cloud OTP",$code).keyboardType(.numberPad) }
            }
            CloudAction(key:"Cloud authorize",accent:accent,icon:"person.badge.key") { authorize(allowWrite:false) }
                .disabled(!canSave)
        }
    }

    @ViewBuilder private var folders: some View {
        CloudHeading("Cloud music folders")
        ForEach(value.folders) { folder in
            HStack {
                Image(systemName:"folder").foregroundStyle(accent)
                Text(folder.title).font(.subheadline).frame(maxWidth:.infinity,alignment:.leading)
                if kind.system {
                    Button { replaceBookmark = folder; picking = true } label: {
                        Image(systemName:"arrow.clockwise").frame(width:44,height:44)
                    }.accessibilityLabel(L10n.text("Cloud relink"))
                }
                Button {
                    manager.forget(folder,in:value)
                    if let updated = manager.account(value.id) { value = updated; if kind.system { write = value.backup || value.sync } }
                } label: { Image(systemName:"minus.circle").frame(width:44,height:44) }
                    .accessibilityLabel(L10n.text("Cloud remove folder"))
            }.padding(.leading,12).background(SpectrumStyle.surface)
        }
        if kind.system {
            CloudAction(key:"Cloud add folder",accent:accent,icon:"folder.badge.plus") {
                replaceBookmark = nil
                picking = true
            }
        } else if kind.configured {
            NavigationLink {
                CloudFolderBrowser(account:value,accent:accent) { folder in
                    guard !value.folders.contains(where:{ $0.path == folder.path }) else { return }
                    value.folders.append(folder)
                    manager.save(value,rescan:true)
                }
            } label: {
                CloudRow(title:L10n.text("Cloud add folder"),accent:accent,symbol:"folder.badge.plus")
            }.buttonStyle(MenuMotionButtonStyle()).disabled(!value.enabled)
        }
    }

    @ViewBuilder private var syncControls: some View {
        CloudHeading("Cloud transfer")
        Toggle(L10n.text("Cloud auto index"),isOn:binding(\.automatic))
        if let message = manager.status[value.id] {
            Text(L10n.text(message) + " · " + L10n.count("%lld tracks",manager.counts[value.id] ?? 0))
                .font(.footnote).foregroundStyle(.secondary)
        }
        CloudAction(key:scanning ? "Cloud stop scan" : "Cloud scan",accent:accent,icon:scanning ? "xmark" : "arrow.clockwise") {
            if scanning { manager.cancel(value.id) } else { manager.scan(value.id) }
        }.disabled(!value.enabled || value.folders.isEmpty)
        CloudHeading("Cloud write")
        hint(kind.system ? "Cloud system destination" : "Cloud write explanation")
        if write {
            Toggle(L10n.text("Cloud backup target"),isOn:binding(\.backup))
            Toggle(L10n.text("Cloud device sync"),isOn:binding(\.sync))
            hint("Cloud sync explanation")
        } else {
            CloudAction(key:"Cloud grant write",accent:accent,icon:"lock.open") { confirmWrite = true }
                .disabled(!value.enabled || busy || editingCredentials || (kind.system && value.folders.isEmpty))
        }
    }

    private func input(_ key: String, _ text: Binding<String>) -> some View {
        TextField(L10n.text(key),text:text)
            .autocorrectionDisabled().textInputAutocapitalization(.never)
            .padding(12).frame(minHeight:48).background(SpectrumStyle.surface)
    }
    private func hint(_ key: String) -> some View {
        Text(L10n.text(key)).font(.footnote).foregroundStyle(.secondary)
    }

    private func checkCurrent(_ original: CloudAccount?) throws {
        try Task.checkCancellation()
        guard manager.account(value.id) == original else { throw CloudError.conflict }
    }

    private func choose(_ url: URL) {
        guard !busy else { return }
        let original = manager.account(value.id)
        connection = Task { @MainActor in
            defer { connection = nil }
            do {
                let folder = try await CloudAuthManager.shared.prepareBookmark(url,account:value,id:replaceBookmark?.id ?? UUID())
                try checkCurrent(original)
                if let index = value.folders.firstIndex(where:{ $0.id == folder.id }) { value.folders[index] = folder }
                else { value.folders.append(folder) }
                if replaceBookmark?.id == value.folders.first?.id {
                    value.backup = false
                    value.sync = false
                    write = false
                }
                value.enabled = true
                value.address = value.folders.first?.title ?? ""
                manager.save(value,rescan:true)
                notice = ""
            } catch { notice = Task.isCancelled ? "Cloud cancelled" : (error as? CloudError)?.key ?? "Cloud request failed" }
        }
    }

    private func authorize(allowWrite: Bool) {
        guard !busy, kind.configured else { return }
        let original = manager.account(value.id)
        notice = ""
        connection = Task { @MainActor in
            defer { connection = nil; secret = ""; code = "" }
            do {
                var slot = value
                slot.enabled = true
                guard slot.hasSafeAddress else { throw CloudError.address }
                if kind.oauth {
                    guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                        .flatMap(\.windows).first(where:\.isKeyWindow) else { throw CloudError.login }
                    let credentials = try await CloudLogin(window:window).signIn(slot,write:allowWrite)
                    try checkCurrent(original)
                    try await CloudAuthManager.shared.store(credentials,slot)
                } else if kind == .mega {
                    if allowWrite, var credentials = try? await CloudAuthManager.shared.credentials(slot) {
                        credentials.write = true
                        try await CloudAuthManager.shared.store(credentials,slot)
                    } else {
                        try await MegaConfiguration.login(slot,email:slot.address,password:secret,code:code,write:allowWrite)
                    }
                } else {
                    _ = try slot.endpoint()
                    var auth: CloudCredentials
                    if allowWrite {
                        auth = try await CloudAuthManager.shared.credentials(slot)
                        auth.write = true
                    } else {
                        guard !secret.isEmpty, !login.isEmpty else { throw CloudError.login }
                        auth = CloudCredentials(login:login,secret:secret,endpoint:slot.address)
                    }
                    try await CloudAuthManager.shared.checkServer(auth,slot)
                    try checkCurrent(original)
                    try await CloudAuthManager.shared.store(auth,slot)
                }
                try checkCurrent(original)
                write = allowWrite
                if !allowWrite { slot.backup = false; slot.sync = false }
                editingCredentials = false
                value = slot
                manager.save(slot,rescan:true)
                notice = allowWrite ? "Cloud write ready" : "Cloud authorized"
            } catch { notice = Task.isCancelled ? "Cloud cancelled" : (error as? CloudError)?.key ?? "Cloud sign in" }
        }
    }
}

@MainActor private struct CloudFolderBrowser: View {
    let account: CloudAccount
    let accent: Color
    let select: (CloudFolder) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var stack: [CloudFile] = []
    @State private var rows: [CloudFile] = []
    @State private var busy = false
    @State private var error = ""
    @State private var revision = UUID()
    private var path: String { stack.last?.path ?? account.root }
    var body: some View {
        CloudPageView(title:"Cloud add folder",accent:accent) {
            if !stack.isEmpty {
                Button { stack.removeLast() } label: {
                    Label(L10n.text("Cloud parent folder"),systemImage:"arrow.up").frame(minHeight:44)
                }
            }
            Text(([account.name] + stack.map(\.name)).joined(separator:" / ")).font(.subheadline.bold()).lineLimit(4)
            CloudAction(key:"Cloud choose folder",accent:accent,icon:"checkmark") {
                select(CloudFolder(path:path,title:stack.last?.name ?? L10n.text("Cloud root")))
                dismiss()
            }.disabled(!error.isEmpty)
            if busy { ProgressView().tint(accent) }
            if !error.isEmpty {
                Text(L10n.text(error))
                Button(L10n.text("RETRY")) { revision = UUID() }.frame(minHeight:44)
            }
            ForEach(rows) { item in
                Button { stack.append(item) } label: {
                    CloudRow(title:item.name,accent:accent,symbol:"folder")
                }.buttonStyle(MenuMotionButtonStyle())
            }
        }.task(id:path + revision.uuidString) {
            busy = true; rows = []; error = ""
            let location = path
            do {
                let provider = try account.provider()
                var cursor: String?
                var seen = Set<String>()
                repeat {
                    let page = try await provider.page(location,cursor:cursor)
                    try Task.checkCancellation()
                    rows += page.items.filter(\.directory)
                    cursor = page.cursor
                    if let cursor, !seen.insert(cursor).inserted { throw CloudError.corrupt }
                } while cursor != nil
            } catch {
                if !Task.isCancelled { self.error = (error as? CloudError)?.key ?? "Cloud request failed" }
            }
            if !Task.isCancelled { busy = false }
        }
    }
}
