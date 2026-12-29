import Combine
import SwiftUI

// "Let's connect your messages": WhatsApp, Ato and Mattermost, signed in to from
// the welcome — mirrored by windows/src/onboarding/connect.ts.
//
// Three rows, one open at a time. A row says what it will ask for before anyone
// presses it, and where it stands afterwards; signing in switches the pill on,
// as Settings does. Nothing here is required: Continue works from every state.

/// The three services the welcome signs in to, and where each stands.
///
/// Held by the model rather than the view, like the rest of the welcome: a
/// language picked half-way rebuilds every view, and must not empty a field.
@MainActor
final class OnboardingServices: ObservableObject {
    enum Service: String, CaseIterable, Identifiable {
        /// In the order they are offered.
        case whatsapp, ato, mattermost

        var id: String { rawValue }
        var pillID: String { "integration_\(rawValue)" }
        var name: String {
            switch self {
            case .whatsapp:   return "WhatsApp"
            case .ato:        return "Ato"
            case .mattermost: return "Mattermost"
            }
        }
        /// What it will ask for, said before it is pressed.
        var asks: Text {
            switch self {
            case .whatsapp:   return Text("Scan a code with your phone")
            case .ato:        return Text("The email and password you use on novo.actuar.com")
            case .mattermost: return Text("The username and password you use on \(MattermostSettings.serverHost)")
            }
        }
    }

    enum Status: Equatable {
        case disconnected
        case connecting
        /// The code WhatsApp Web is showing, for the phone to scan.
        case needsQR(NSImage)
        case connected(String?)
        case failed(String)

        var isConnected: Bool {
            if case .connected = self { return true }
            return false
        }
    }

    struct SignIn: Equatable {
        var url = "", login = "", password = ""
    }

    @Published var status: [Service: Status] = [:]
    @Published var open: Service?
    @Published var ato = SignIn()
    @Published var mattermost = SignIn(url: MattermostSettings.serverURL)
    /// Signed in to from here, and still waiting to hear how it went.
    @Published var asked = Set<Service>()
    /// Why each last failed, kept up while its client tries again by itself.
    fileprivate var refused: [Service: String] = [:]

    /// What signs in: `goLive` in the app, made-up in a preview.
    var signIn: (Service, SignIn) -> Void = { _, _ in }
    /// Loads WhatsApp Web out of sight, for the code it shows — and lets it go.
    var link: () -> Void = {}
    var stopLinking: () -> Void = {}

    fileprivate var following = Set<AnyCancellable>()

    func standing(_ service: Service) -> Status { status[service] ?? .disconnected }

    /// The screen is being left. A sign-in goes on without it; a code to scan
    /// has nobody to scan it.
    func leave() {
        stopLinking()
        if open == .whatsapp { open = nil }
    }
}

#if !APPSTORE
extension OnboardingServices {
    /// Hands the rows to the clients Settings signs in to: what one of them says
    /// is what its row says, whoever asked.
    func goLive() {
        MattermostClient.shared.$state
            .sink { [weak self] state in
                switch state {
                case .disconnected:        self?.stands(.mattermost, .disconnected)
                case .connecting:          self?.stands(.mattermost, .connecting)
                case .connected(let name): self?.stands(.mattermost, .connected(name.isEmpty ? nil : name))
                case .failed(let reason):  self?.stands(.mattermost, .failed(reason))
                }
            }
            .store(in: &following)

        AtoClient.shared.$state
            .sink { [weak self] state in
                switch state {
                case .disconnected:        self?.stands(.ato, .disconnected)
                case .connecting:          self?.stands(.ato, .connecting)
                case .connected(let name): self?.stands(.ato, .connected(name.isEmpty ? nil : name))
                case .failed(let reason):  self?.stands(.ato, .failed(reason))
                }
            }
            .store(in: &following)

        let whatsApp = WhatsAppWebController.shared
        whatsApp.$state.combineLatest(whatsApp.$linking)
            .sink { [weak self] state, linking in
                switch (state, linking) {
                case (.connected, _):         self?.stands(.whatsapp, .connected(nil))
                case (.failed(let reason), _): self?.stands(.whatsapp, .failed(reason))
                case (_, .code(let image)):   self?.stands(.whatsapp, .needsQR(image))
                case (_, .waiting), (.connecting, _): self?.stands(.whatsapp, .connecting)
                // A phone that unlinked this Mac leaves the page asking, with
                // no one here having asked it to: a row still to be pressed.
                case (.disconnected, .none), (.needsQR, .none): self?.stands(.whatsapp, .disconnected)
                }
            }
            .store(in: &following)

        signIn = { service, typed in
            switch service {
            case .mattermost:
                MessagingCoordinator.shared.signInToMattermost(url: typed.url, login: typed.login, password: typed.password)
            case .ato:
                MessagingCoordinator.shared.signInToAto(email: typed.login, password: typed.password)
            case .whatsapp:
                break
            }
        }
        link = { whatsApp.link() }
        stopLinking = { whatsApp.stopLinking() }
    }

    private func stands(_ service: Service, _ now: Status) {
        guard status[service] != now else { return }
        status[service] = now
        guard now.isConnected else { return }
        // In the Keychain by now, and of no more use here.
        switch service {
        case .mattermost: mattermost.password = ""
        case .ato:        ato.password = ""
        case .whatsapp:   break
        }
    }
}
#endif

struct OnboardingConnectScreen: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject var services: OnboardingServices
    @ObservedObject var state: AppState

    private typealias Service = OnboardingServices.Service
    private typealias Status = OnboardingServices.Status

    private enum Field: Hashable { case url(Service), login(Service), password(Service) }
    @FocusState private var focused: Field?

    private let primary = Color(hex: "#F5F6F8")
    private let secondary = Color(hex: "#8E939C")
    private let accent = Color(hex: "#3B9EFF")
    private let whatsAppGreen = Color(hex: MessageSource.whatsapp.accentHex)

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 6) {
                Text("Let's connect your messages")
                    .font(.system(size: 19, weight: .semibold))
                Text("Only the ones you use. It can also wait for later, in Settings.")
                    .font(.system(size: 12.5))
                    .foregroundColor(secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: 6) {
                ForEach(Service.allCases) { row($0) }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: services.open)
        .onChange(of: services.status) { old, new in
            for service in Service.allCases where new[service] != old[service] {
                switch new[service] {
                case .connected:
                    services.asked.remove(service)
                    services.refused[service] = nil
                    guard let was = old[service], !was.isConnected else { continue }
                    // Just signed in: the row has done its job.
                    if services.open == service { services.open = nil }
                    model.picked()
                case .failed(let reason):
                    services.refused[service] = reason
                    guard services.asked.remove(service) != nil, services.open == service else { continue }
                    // Refused: most likely the password, so that is where to
                    // type — once the fields can be typed in again.
                    DispatchQueue.main.async { focused = .password(service) }
                default:
                    break
                }
            }
        }
    }

    // MARK: A row

    private func row(_ service: Service) -> some View {
        let status = services.standing(service)
        let isOpen = services.open == service
        return VStack(spacing: 0) {
            Button { toggle(service) } label: {
                HStack(spacing: 11) {
                    logo(service).frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: service.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(primary)
                        line(service, status, isOpen: isOpen)
                            .font(.system(size: 11))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    trailing(status, isOpen: isOpen)
                }
                .padding(.horizontal, 12)
                .frame(height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isOpen {
                Group {
                    if service == .whatsapp {
                        code(status)
                    } else {
                        form(service, status)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 2)
                .padding(.bottom, 12)
                .transition(.opacity)
            }
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private func logo(_ service: Service) -> some View {
        switch service {
        case .whatsapp:
            Image(systemName: "phone.bubble.fill").font(.system(size: 18)).foregroundColor(whatsAppGreen)
        case .ato:        PillLogo.ato.view(side: 24, detail: .full)
        case .mattermost: PillLogo.mattermost.view(side: 21, detail: .full)
        }
    }

    /// The line under a name: what it will ask for, then where it stands.
    private func line(_ service: Service, _ status: Status, isOpen: Bool) -> Text {
        switch status {
        case .connected(let name?):
            return Text("Connected as \(name)").foregroundColor(.green)
        case .connected:
            return Text("Connected").foregroundColor(.green)
        case .connecting:
            return (service == .whatsapp ? Text("Opening WhatsApp…") : Text("Connecting…")).foregroundColor(.yellow)
        case .needsQR:
            return Text("Waiting for the QR code to be scanned").foregroundColor(.yellow)
        // Open, the reason is said beside the fields, where it can be put right.
        case .failed(let reason) where !isOpen || service == .whatsapp:
            return Text(verbatim: reason).foregroundColor(.red)
        case .failed, .disconnected:
            return service.asks.foregroundColor(secondary)
        }
    }

    @ViewBuilder private func trailing(_ status: Status, isOpen: Bool) -> some View {
        if status.isConnected {
            Image(systemName: "checkmark")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundColor(.black)
                .frame(width: 20, height: 20)
                .background(Circle().fill(.green))
        } else if isOpen {
            Image(systemName: "chevron.up")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(secondary)
                .frame(width: 20, height: 20)
        } else {
            Text("Connect")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(primary)
                .padding(.horizontal, 11)
                .frame(height: 24)
                .background(Capsule().fill(Color.white.opacity(0.11)))
        }
    }

    private func toggle(_ service: Service) {
        guard !services.standing(service).isConnected else { return }
        if services.open == .whatsapp { services.stopLinking() }
        services.open = services.open == service ? nil : service
        guard let open = services.open else { return }
        if open == .whatsapp { turnOn(open); services.link(); return }
        // After the row has opened, or the focus lands on nothing. The address
        // is there already, so the username is what is left to type.
        DispatchQueue.main.async {
            focused = open == .mattermost && services.mattermost.url.trimmed.isEmpty ? .url(open) : .login(open)
        }
    }

    /// A pill has to be on for its service to run.
    private func turnOn(_ service: Service) {
        if !state.activeIntegrations.contains(service.pillID) { state.toggleIntegration(service.pillID) }
    }

    // MARK: WhatsApp: a code for the phone

    private func code(_ status: Status) -> some View {
        HStack(spacing: 18) {
            ZStack {
                if case .needsQR(let image) = status {
                    RoundedRectangle(cornerRadius: 12).fill(.white)
                    Image(nsImage: image).resizable().interpolation(.high).frame(width: 146, height: 146)
                        .accessibilityLabel(Text("WhatsApp's QR code"))
                } else {
                    RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.07))
                    if case .failed = status {
                        Button("Try again") { services.link() }.buttonStyle(.borderedProminent).tint(accent)
                    } else {
                        ProgressView().controlSize(.regular)
                    }
                }
            }
            .frame(width: 160, height: 160)
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    step(1, Text("Open WhatsApp on your phone"))
                    step(2, Text("Go to Settings › Linked devices"))
                    step(3, Text("Tap Link a device and point it at this code"))
                }
                Text("It works like WhatsApp Web: you can unlink it from your phone whenever you want.")
                    .font(.system(size: 11))
                    .foregroundColor(secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func step(_ number: Int, _ text: Text) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Text(verbatim: "\(number)")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(whatsAppGreen)
                .frame(width: 18, height: 18)
                .background(Circle().fill(whatsAppGreen.opacity(0.18)))
            text.font(.system(size: 12.5))
                .foregroundColor(Color(hex: "#B8BCC4"))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 1.5)
        }
    }

    // MARK: Ato and Mattermost: fields

    private func form(_ service: Service, _ status: Status) -> some View {
        let typed = service == .ato ? $services.ato : $services.mattermost
        // Only the try that was asked for: a client that goes on trying by itself
        // must not take the fields from whoever is putting them right.
        let busy = status == .connecting && services.asked.contains(service)
        let reason: String? = switch status {
        case .failed(let reason):          reason
        case .connecting where !busy:      services.refused[service]
        default:                           nil
        }
        return VStack(spacing: 8) {
            if service == .mattermost {
                // Verbatim: as a key, the example address is drawn as a link.
                field(.url(service), TextField("", text: typed.url, prompt: Text(verbatim: L("Server URL  (https://chat.example.com)"))))
            }
            HStack(spacing: 8) {
                field(.login(service), TextField("", text: typed.login,
                                                 prompt: service == .ato ? Text("Email") : Text("Username or email")))
                field(.password(service), SecureField("", text: typed.password, prompt: Text("Password")))
            }
            HStack(spacing: 12) {
                Group {
                    if let reason {
                        Text(verbatim: reason).foregroundColor(.red)
                    } else {
                        Text("The password stays on this computer, in the system's vault.").foregroundColor(secondary)
                    }
                }
                .font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { submit(service) } label: {
                    HStack(spacing: 6) {
                        if busy { ProgressView().controlSize(.mini) }
                        (busy ? Text("Signing in…") : Text("Sign in")).font(.system(size: 12, weight: .semibold))
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
                // Return signs in while a form is open; Continue has it otherwise.
                .keyboardShortcut(.defaultAction)
                .disabled(busy || !isFilled(service))
            }
            .frame(minHeight: 28)
        }
        .disabled(busy)
    }

    private func field(_ which: Field, _ field: some View) -> some View {
        field
            .textFieldStyle(.plain)
            .labelsHidden()
            .font(.system(size: 12.5))
            .foregroundColor(primary)
            .focused($focused, equals: which)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(focused == which ? accent : Color.white.opacity(0.10), lineWidth: 1))
    }

    private func isFilled(_ service: Service) -> Bool {
        let typed = service == .ato ? services.ato : services.mattermost
        return !typed.login.trimmed.isEmpty && !typed.password.isEmpty
            && (service == .ato || !typed.url.trimmed.isEmpty)
    }

    private func submit(_ service: Service) {
        guard isFilled(service) else { return }
        turnOn(service)
        services.asked.insert(service)
        services.signIn(service, service == .ato ? services.ato : services.mattermost)
    }
}
