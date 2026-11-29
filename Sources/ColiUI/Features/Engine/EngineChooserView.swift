import ColiUICore
import SwiftUI

/// EngineSetup.dc.html: shown in place of the content when Automatic finds no engine answering.
/// Installed engines start from here; ColiUI reopens on the first one that answers.
struct EngineChooserView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                LineIcon(kind: .containers).icon(Palette.grayDot, size: 40)
                Text("Choose your Docker engine").font(.ui(17, .semibold))
                Text("No engine is running. Start the one you use and ColiUI connects to it as soon as it answers.")
                    .font(.ui(13))
                    .foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { Palette.headerDivider.frame(height: 1) }
                    EngineChoiceRow(row: row)
                }
            }
            .background(Palette.card, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.cardBorder, lineWidth: 1))
            Text("Already running one? ColiUI checks every few seconds. Change the engine any time in Settings › General.")
                .font(.ui(11))
                .foregroundStyle(Palette.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(width: 520)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Installed engines first, then the ones to download, then a custom socket.
    private var rows: [EngineChoice.Row] {
        let engines: [EngineChoice.Row] = DockerEngineKind.detectionOrder.map { kind in
            let installed = kind == .colima ? model.isColimaInstalled : model.installedApp(for: kind) != nil
            return EngineChoice.Row(kind: kind, isInstalled: installed, profile: model.settings.defaultProfile)
        }
        return engines.filter(\.isInstalled) + engines.filter { !$0.isInstalled } + [EngineChoice.Row.custom]
    }
}

extension EngineChoice {
    /// One line of the engine chooser.
    struct Row: Identifiable {
        let kind: DockerEngineKind?
        let isInstalled: Bool
        let profile: String

        var id: String { kind?.rawValue ?? "custom" }
        static let custom = Row(kind: nil, isInstalled: true, profile: "")

        var name: String { kind?.displayName ?? "Custom socket" }
        var letter: String { kind.map { String($0.displayName.prefix(1)) } ?? "~" }

        var color: Color {
            switch kind {
            case .colima: Palette.engineColima
            case .orbStack: Palette.engineOrbStack
            case .dockerDesktop: Palette.engineDockerDesktop
            case .rancherDesktop: Palette.engineRancher
            case .other, nil: Palette.engineCustom
            }
        }

        var detail: String {
            guard let kind else { return "Any Docker Engine socket, for example over SSH" }
            if !isInstalled { return kind == .colima ? "brew install colima" : downloadURL?.host() ?? "" }
            return kind == .colima ? "Profile \(profile) · ~/.colima/\(profile)" : "Starts and stops in \(kind.displayName)"
        }

        var downloadURL: URL? {
            switch kind {
            case .colima: URL(string: "https://github.com/abiosoft/colima#installation")
            case .dockerDesktop: URL(string: "https://www.docker.com/products/docker-desktop/")
            case .orbStack: URL(string: "https://orbstack.dev")
            case .rancherDesktop: URL(string: "https://rancherdesktop.io")
            case .other, nil: nil
            }
        }

        var actionTitle: String {
            guard let kind else { return "Set up…" }
            guard isInstalled else { return "Get it ↗" }
            return kind == .colima ? "Start Colima" : "Open \(kind.displayName)"
        }
    }
}

private struct EngineChoiceRow: View {
    @Environment(AppModel.self) private var model
    let row: EngineChoice.Row

    var body: some View {
        HStack(spacing: 12) {
            Text(row.letter)
                .font(.ui(13, .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(row.color, in: .rect(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(row.name).font(.ui(13, .semibold))
                    tag
                }
                Text(row.detail).font(.ui(11)).foregroundStyle(Palette.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let kind = row.kind, model.awaitingEngine == kind {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for \(row.name)…").font(.ui(12)).foregroundStyle(Palette.tertiary)
                }
            } else if row.kind != nil && !row.isInstalled {
                Button { if let url = row.downloadURL { NSWorkspace.shared.open(url) } } label: {
                    Text(row.actionTitle).font(.ui(12, .medium)).foregroundStyle(Palette.accent)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 6)
            } else {
                Button(action: act) { Text(row.actionTitle) }
                    .buttonStyle(PillButtonStyle())
                    .disabled(model.awaitingEngine != nil && row.kind != nil)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 60)
    }

    @ViewBuilder
    private var tag: some View {
        let installed = row.kind != nil && row.isInstalled
        Text(row.kind == nil ? "Advanced" : installed ? "Installed" : "Not installed")
            .font(.ui(11, .semibold))
            .foregroundStyle(installed ? Palette.greenText : Palette.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(installed ? Palette.greenPill : Palette.chip, in: .capsule)
    }

    private func act() {
        if let kind = row.kind {
            model.startEngine(kind)
        } else {
            model.settings.engine = .custom
            model.settings.tab = .general
            model.isSettingsPresented = true
        }
    }
}

/// "Switching to OrbStack": over the window while ColiUI reopens on another engine.
struct EngineSwitchOverlay: View {
    let name: String

    var body: some View {
        ZStack {
            Palette.modalBackdrop.ignoresSafeArea().contentShape(.rect)
            HStack(spacing: 14) {
                ProgressView().controlSize(.regular)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Switching to \(name)").font(.ui(14, .semibold))
                    Text("ColiUI reopens in a moment. Your containers keep running.")
                        .font(.ui(12))
                        .foregroundStyle(Palette.secondary)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(width: 360, alignment: .leading)
            .background(Palette.card, in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Palette.cardBorder, lineWidth: 1))
            .shadow(color: Palette.glassShadow, radius: 25, y: 18)
        }
        .ignoresSafeArea()
    }
}
