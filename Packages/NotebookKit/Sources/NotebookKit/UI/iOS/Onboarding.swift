#if os(iOS)
import SwiftUI
import UIKit

extension Workspace {
    /// No folder and no file kept on its own: Nextcloud, say, gives Leaf no folders, and its files are enough to show.
    var hasNothingToShow: Bool { locations.isEmpty && keptFiles.isEmpty }
}

/// The welcome, in two steps: where your notes live, then, once a folder is added, the daily notes found in it.
struct Onboarding: View {
    let workspace: Workspace
    let startWriting: () -> Void
    @State private var picksFolder = false
    @State private var changesDailyNotes = false
    @Bindable private var settings = NotebookSettings.shared

    var body: some View {
        let daily = workspace.hasNothingToShow ? nil : workspace.dailyNotes
        ScrollView {
            VStack(spacing: 0) {
                Image(uiImage: Self.appIcon)
                    .resizable()
                    .frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .padding(.top, 36)
                    .padding(.bottom, 20)
                    .accessibilityHidden(true)
                if let daily {
                    dailyNotesStep(daily)
                } else {
                    placeStep
                }
            }
            .frame(maxWidth: 480)
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity)
        }
        // A bar, as the system's are: what scrolls under the buttons fades out instead of showing through them.
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 12) {
                if daily != nil {
                    primary("Start Writing", "square.and.pencil") {
                        startWriting()
                        workspace.openTodaysNoteFirst()
                    }
                    .disabled(workspace.isFindingDailyNotes)
                } else {
                    primary("Choose a Folder", "folder") { picksFolder = true }
                    Button("Keep Notes on This iPhone") { workspace.addLocation(Workspace.onDeviceFolder) }
                        .font(.subheadline)
                    Text("Choose the folder your Mac uses in iCloud Drive to have the same notes on both.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 12)
            .padding(.top, 8)
        }
        .animation(.default, value: daily == nil)
        .folderImporter(isPresented: $picksFolder, workspace: workspace)
        .sheet(isPresented: $changesDailyNotes) {
            NavigationStack {
                DailyNotesSettings(workspace: workspace)
                    .navigationTitle("Daily Notes")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { changesDailyNotes = false } }
                    }
            }
        }
    }

    // MARK: - Where your notes live

    @ViewBuilder private var placeStep: some View {
        title("Welcome to Leaf", "Calm, fast notes, kept as plain Markdown files you own.")
        VStack(alignment: .leading, spacing: 22) {
            point("doc.text", "Plain files", "Every note is a .md file. Open it in any app.")
            point("icloud", "iCloud Drive", "Keep the folder there, and your iPhone and Mac stay in step.")
            point("calendar", "Today first", "Leaf opens on today’s note, ready to write.")
        }
        .padding(.bottom, 24)
    }

    // MARK: - Daily notes

    @ViewBuilder private func dailyNotesStep(_ daily: DailyNotes) -> some View {
        title("A Note for Every Day", "Leaf opens on today’s note, named by its date.")
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                if workspace.isFindingDailyNotes {
                    ProgressView()
                    Text("Looking for your daily notes…").foregroundStyle(.secondary)
                } else {
                    Text(summary(of: daily))
                }
                Spacer(minLength: 12)
                Button("Change") { changesDailyNotes = true }
                    .disabled(workspace.isFindingDailyNotes)
            }
            .padding(16)
            Divider().padding(.leading, 16)
            Toggle("Open today’s note when Leaf opens", isOn: Binding(get: { daily.opensOnStartup }, set: { opens in
                var changed = daily
                changed.opensOnStartup = opens
                settings.dailyNotes = changed
            }))
            .padding(16)
        }
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.bottom, 24)
    }

    /// The daily notes in plain words: "Daily notes are in daily-notes, named like 2026-12-03."
    private func summary(of daily: DailyNotes) -> String {
        let folder = daily.folder.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")).isEmpty
            ? workspace.folderName(daily.locationURL) : daily.folder
        // One look at the disk, not a scan: a folder that isn't there yet is made with the first note.
        let verb = FileManager.default.fileExists(atPath: daily.folderURL.path) ? "are in" : "go in"
        return "Daily notes \(verb) \(folder), named like \(daily.dateFormat.string(from: Date()))."
    }

    // MARK: - Parts

    private func title(_ title: String, _ text: String) -> some View {
        VStack(spacing: 12) {
            Text(title)
                .font(.largeTitle.bold())
            Text(text)
                .font(.body)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(.bottom, 36)
    }

    private func primary(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .frame(maxWidth: 360)
                .padding(.vertical, 6)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
    }

    private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    /// The app's icon, as the Home Screen shows it.
    static var appIcon: UIImage {
        let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        let name = (primary?["CFBundleIconFiles"] as? [String])?.last ?? primary?["CFBundleIconName"] as? String ?? "AppIcon"
        return UIImage(named: name) ?? UIImage(systemName: "book.closed.fill") ?? UIImage()
    }
}
#endif
