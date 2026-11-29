import SwiftUI

/// "The radial menu needs Accessibility again": the notch card shown once per
/// version when the ring is on and macOS has forgotten (or still refuses) the
/// permission — what used to happen silently after every update.
///
/// Built like the update card. Nothing starts from `onAppear`: the island
/// builds every view whenever it opens, so the once-a-second recheck only
/// runs while this card is the island's view.
struct AccessibilityCardView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var trust = AppRingCoordinator.shared.trust

    var body: some View {
        ZStack {
            CardBackground(wash: .pink)
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    who
                    Text(trust.trust == .stale ? "Accessibility needs switching off and on"
                                               : "The radial menu needs Accessibility again")
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.top, 4)
                    Text(trust.trust == .stale ? "It is on, but macOS still refuses it after the update."
                                               : "macOS forgot the permission after an update.")
                        .font(.system(size: 13))
                        .foregroundColor(Color(hex: "#9398A1"))
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .padding(.top, 1)
                    HStack(spacing: 7) {
                        PrimaryButton(L("Open Settings")) { AccessibilityTrust.requestAndOpenSettings() }
                        SecondaryButton(L("Not now")) {
                            NotificationCenter.default.post(name: .islandCollapse, object: nil)
                        }
                    }
                    .padding(.top, 8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                ZStack {
                    Circle().fill(Color(hex: "#F472B6").opacity(0.16))
                    Circle().strokeBorder(Color(hex: "#F472B6").opacity(0.7), lineWidth: 1.5)
                    Image(systemName: "accessibility")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundColor(Color(hex: "#FBCFE8"))
                }
                .frame(width: 46, height: 46)
                .accessibilityHidden(true)
            }
            .padding(.leading, IslandConst.lead(108, flush: 18, hidden: state.hideCharacters))
            .padding(.trailing, 18)
        }
        .task(id: state.view == .accessibility) {
            guard state.view == .accessibility else { return }
            while !Task.isCancelled {
                trust.recheck()
                if trust.trust == .granted {
                    NotificationCenter.default.post(name: .islandCollapse, object: nil)
                    return
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var who: some View {
        HStack(spacing: 7) {
            Circle().fill(Color(hex: "#F472B6")).frame(width: 7, height: 7)
            Text(verbatim: "Notchy").font(.system(size: 12, weight: .semibold)).foregroundColor(Color(hex: "#F5F6F8"))
            Text("radial menu").font(.system(size: 12)).foregroundColor(Color(hex: "#9398A1"))
        }
    }
}
