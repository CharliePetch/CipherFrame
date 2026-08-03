import SwiftUI

struct SettingsView: View {
    @Environment(AppEnvironment.self) private var env

    /// Station reads (identity, capacity, IPNS recovery) live in the view model,
    /// the way every other CipherFrame screen that talks to the station does.
    /// The edit buffers below stay view-local: they're transient text-field state
    /// that never outlives the screen.
    @State private var vm: SettingsViewModel?

    @State private var gatewayURL: String = ""
    @State private var apiNodeURL: String = ""
    @State private var biometricEnabled = BiometricAuthService.isEnabled
    @State private var showPrivacy = false
    @State private var showStationQR = false
    @State private var showSignOutConfirm = false
    @State private var showAddStation = false

    var body: some View {
        List {
            stationSection
            if let vm, let storage = vm.storage {
                storageSection(vm, storage)
            }
            privacySection
            followersSection
            networkSection
            securitySection
            aboutSection
            dangerSection
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        // Renders because Settings is pushed onto the NavigationStack that
        // MainTabView wraps around the Profile tab — a toolbar with no enclosing
        // stack would silently draw nothing.
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { stationSwitcher }
        }
        .sheet(isPresented: $showPrivacy) {
            PrivacyMigrationView(clientProfile: env.myClientProfile) { await env.refreshOwnProfile() }
        }
        .sheet(isPresented: $showStationQR) {
            StationQRCodeSheet()
        }
        .fullScreenCover(isPresented: $showAddStation) {
            AddStationView()
        }
        .onAppear {
            gatewayURL = env.gateway.gatewayBaseURL
            apiNodeURL = env.gateway.ipfsAPINodeURL ?? ""
        }
        .task {
            if vm == nil { vm = SettingsViewModel(env: env) }
            await vm?.load()
        }
        .refreshable { await vm?.load() }
        // Names the station in the title, the button and the message. With more
        // than one paired, "sign out" without a name is a destructive action
        // whose target the user has to guess — and the keys it drops are the
        // only copy on this device.
        .confirmationDialog("Sign out of \(activeStationName)?",
                            isPresented: $showSignOutConfirm,
                            titleVisibility: .visible) {
            Button("Sign out of \(activeStationName)", role: .destructive) {
                if let uid = env.activeStationUid { env.signOutOfStation(uid) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(signOutMessage)
        }
    }

    // MARK: - Station switcher

    private var activeStationName: String {
        guard let creds = env.credentialStore.credentials else { return "this station" }
        return env.displayName(for: creds)
    }

    private var signOutMessage: String {
        let base = "This device's post-quantum keys for \(activeStationName) are deleted from the keychain, along with everything it decrypted here. You'll need to pair again to get back in."
        let others = env.stations.filter { $0.stationUid != env.activeStationUid }
        if others.count == 1, let next = others.first {
            return base + " You stay signed in to \(env.displayName(for: next))."
        } else if others.count > 1 {
            return base + " Your \(others.count) other stations are untouched."
        }
        return base
    }

    /// Top-right of Settings. With one station paired it still reads as a
    /// station picker showing which one you're acting as — the second entry is
    /// how you get a second station, not a stub for a missing feature.
    /// One row of the switcher: name, then uid + host underneath, and a checkmark
    /// on the station currently acting.
    private func stationMenuRow(_ station: DeviceCredentials) -> some View {
        Button {
            // Deferred a tick: this button's own menu is inside the view tree
            // that switching tears down.
            let uid = station.stationUid
            DispatchQueue.main.async { env.switchStation(to: uid) }
        } label: {
            // Two Texts render as title + subtitle in an iOS menu. The subtitle
            // carries the uid and host, because two stations can publish the
            // same display name.
            Text(env.displayName(for: station))
            Text(env.subtitle(for: station))
            if station.stationUid == env.activeStationUid {
                Image(systemName: "checkmark")
            }
        }
    }

    private var stationSwitcher: some View {
        Menu {
            Section("Acting as") {
                ForEach(env.stations, id: \.stationUid) { station in
                    stationMenuRow(station)
                }
            }
            Divider()
            Button { showAddStation = true } label: {
                Label("Add another station", systemImage: "plus.circle")
            }
        } label: {
            HStack(spacing: 4) {
                Text(activeStationName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
            }
            .font(.subheadline)
            .frame(maxWidth: 160, alignment: .trailing)
        }
        .accessibilityLabel("Switch station. Acting as \(activeStationName)")
    }

    private var stationSection: some View {
        Section {
            if let creds = env.credentialStore.credentials {
                infoRow("Endpoint", creds.stationEndpoint)
                infoRow("Station ID", String(creds.stationUid.prefix(18)) + "…")
                infoRow("Device", creds.deviceUid)
            }
            if let profile = vm?.profile {
                if let total = profile.manifestPostsTotal {
                    infoRow("Total posts", "\(total)")
                }
                if let mine = vm?.ownClientPostCount {
                    infoRow("Photos", "\(mine)")
                }
                infoRow("IPFS peer", String(profile.ipfsPeerId.prefix(16)) + "…")
            }
            // Deliberately the same value the Refresh button resolves, not the raw
            // `ipnsName` field: a device paired before stations advertised
            // `ipns_name` falls back to the peer id, and showing nothing here while
            // Refresh silently used something else would misreport what it does.
            if let ipns = env.credentialStore.credentials?.ipnsRecoveryName, !ipns.isEmpty {
                infoRow("IPNS name", String(ipns.prefix(16)) + "…")
            }

            // Sits under the IPNS name because that is what the code carries —
            // not the endpoint above it, which changes on every station restart.
            Button { showStationQR = true } label: {
                Label("Show QR code", systemImage: "qrcode")
            }

            Button { Task { await vm?.refreshEndpointViaIPNS() } } label: {
                HStack {
                    Label("Refresh endpoint via IPNS", systemImage: "arrow.triangle.2.circlepath")
                    if vm?.isBusy == true {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(vm == nil || vm?.isBusy == true)
        } header: {
            Text("Station")
        } footer: {
            if let error = vm?.error {
                Text(error).foregroundStyle(CipherTheme.danger)
            } else {
                Text("If the station's tunnel URL changed — a reboot, a fresh tunnel — Refresh reads the current one from its IPNS record.")
            }
        }
    }

    private func storageSection(_ vm: SettingsViewModel, _ storage: StorageInfo) -> some View {
        Section {
            if let ipfs = storage.ipfs {
                usageBar(
                    title: "IPFS repo",
                    icon: "externaldrive.fill",
                    trailing: "\(vm.formatBytes(ipfs.repoSizeBytes)) of \(vm.formatBytes(ipfs.storageMaxBytes))",
                    used: ipfs.repoSizeBytes,
                    total: ipfs.storageMaxBytes,
                    percent: ipfs.usedPercent,
                    detail: "\(ipfs.numObjects) objects · \(String(format: "%.1f", ipfs.usedPercent))% used"
                )
            }

            if let device = storage.device {
                usageBar(
                    title: "Device disk",
                    icon: "internaldrive",
                    trailing: "\(vm.formatBytes(device.freeBytes)) free",
                    used: device.usedBytes,
                    total: device.totalBytes,
                    percent: device.usedPercent,
                    detail: "\(vm.formatBytes(device.usedBytes)) of \(vm.formatBytes(device.totalBytes)) · \(String(format: "%.1f", device.usedPercent))% used"
                )
            }

            if let clients = storage.clients, !clients.isEmpty {
                ForEach(clients.sorted(by: { $0.value.sizeBytes > $1.value.sizeBytes }), id: \.key) { key, info in
                    HStack(spacing: 8) {
                        Label(vm.clientDisplayName(key), systemImage: vm.clientIcon(key))
                            .font(.subheadline)
                        if key == Constants.clientName { thisAppChip }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(vm.formatBytes(info.sizeBytes)).font(.subheadline)
                            Text("\(info.postCount) item\(info.postCount == 1 ? "" : "s")")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } header: {
            Text("Storage")
        } footer: {
            if let total = storage.totalContentBytes {
                Text("\(vm.formatBytes(total)) of content across every app on this station.")
            }
        }
    }

    private var privacySection: some View {
        Section("Privacy") {
            Button { showPrivacy = true } label: {
                HStack {
                    Label(env.myClientProfile?.isPrivate == true ? "Private account" : "Public account",
                          systemImage: env.myClientProfile?.isPrivate == true ? "lock.fill" : "globe")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
            }
            .tint(.primary)
        }
    }

    private var followersSection: some View {
        Section("People") {
            NavigationLink { StationAdminView() } label: {
                Label("Manage followers", systemImage: "person.2.badge.gearshape")
            }
        }
    }

    private var networkSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("IPFS gateway").font(.caption).foregroundStyle(.secondary)
                TextField("https://ipfs.io/ipfs/", text: $gatewayURL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .onSubmit { env.gateway.updateGateway(gatewayURL) }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("IPFS API node (for IPNS, optional)").font(.caption).foregroundStyle(.secondary)
                TextField("http://192.168.x.x:5001", text: $apiNodeURL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .onSubmit { env.gateway.ipfsAPINodeURL = apiNodeURL.isEmpty ? nil : apiNodeURL }
            }
            Button("Save network settings") {
                env.gateway.updateGateway(gatewayURL)
                env.gateway.ipfsAPINodeURL = apiNodeURL.isEmpty ? nil : apiNodeURL
            }
            .font(.subheadline)
        } header: { Text("Network") } footer: {
            Text("Content is fetched from this gateway. An API node helps resolve a station's IPNS address if its tunnel URL changes.")
        }
    }

    private var securitySection: some View {
        Section("Security") {
            if BiometricAuthService.isBiometricAvailable {
                Toggle(isOn: $biometricEnabled) {
                    Label("Lock with \(BiometricAuthService.biometricName)", systemImage: BiometricAuthService.biometricIcon)
                }
                .onChange(of: biometricEnabled) { _, on in BiometricAuthService.isEnabled = on }
            } else {
                Label("Biometrics unavailable", systemImage: "lock.slash").foregroundStyle(.secondary)
            }
        }
    }

    private var aboutSection: some View {
        Section {
            infoRow("Client", "CipherFrame \(Constants.clientVersion)")
            infoRow("Protocol", "Cipher Station · ML-KEM-768 / ML-DSA-65")
        } header: {
            HStack(spacing: 6) {
                CipherMark(size: 18)
                Text("About")
            }
            .foregroundStyle(CipherTheme.muted)
        }
    }

    private var dangerSection: some View {
        Section {
            Button(role: .destructive) { showSignOutConfirm = true } label: {
                Label("Sign out of \(activeStationName)", systemImage: "rectangle.portrait.and.arrow.right")
            }
        } footer: {
            if env.stations.count > 1 {
                Text("Applies to the station you're acting as. Your other \(env.stations.count - 1) stay paired.")
            }
        }
    }

    // MARK: - Row primitives

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing).font(.callout)
        }
    }

    private func usageBar(title: String,
                          icon: String,
                          trailing: String,
                          used: Int,
                          total: Int,
                          percent: Double,
                          detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(title, systemImage: icon).font(.subheadline.weight(.medium))
                Spacer()
                Text(trailing).font(.caption).foregroundStyle(.secondary)
            }
            // One accent, and danger only where missing the signal costs
            // something: a repo this close to full stops accepting uploads.
            ProgressView(value: Double(used), total: Double(max(total, 1)))
                .tint(percent > 90 ? CipherTheme.danger : CipherTheme.accent)
            Text(detail).font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }

    private var thisAppChip: some View {
        Text("this app")
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(CipherTheme.accentSoft, in: Capsule())
            .foregroundStyle(CipherTheme.accent)
    }
}
