import Foundation

/// What making a day's note found: the note there already (or only iCloud's stand-in of it), the note made from the
/// template, or nothing it could write.
enum DailyNoteFile: Equatable, Sendable {
    case existing
    /// `folder` is the folder to show the change in, `listing` what it shows there: the note, or the first folder made
    /// for it.
    case made(text: String, folder: URL, listing: FileNode.Listing?)
    case failed
}

/// Daily notes, as in Obsidian: today's note opened from ⌘K, made from a template the first time, and the notes of
/// the days before and after it.
@MainActor
extension Workspace {
    /// The daily notes in use, with the locations open now.
    var dailyNotes: DailyNotes? {
        DailyNotes.resolved(saved: NotebookSettings.shared.dailyNotes, locations: locations.map(\.url))
    }

    #if os(iOS)
    /// A location just added: its daily notes are found off the main thread (`DailyNotes.detected`) and kept, with
    /// today's note opening as Leaf opens, as is usual on the iPhone. Not when the daily notes kept are in a location
    /// still open: adding another folder doesn't move them.
    func findDailyNotes(in location: URL) {
        if let kept = NotebookSettings.shared.dailyNotes, locations.contains(where: { FileNode.samePath($0.url, kept.locationURL) }) { return }
        isFindingDailyNotes = true
        Task {
            var found = await Task.detached(priority: .userInitiated) { DailyNotes.detected(in: location) }.value
            found.opensOnStartup = true
            NotebookSettings.shared.dailyNotes = found
            isFindingDailyNotes = false
        }
    }
    #endif

    /// Today's note as the first thing Leaf shows, as it starts: on the iPhone its screen is there in the first frame
    /// (`firstNote`), and its text once it has been made.
    func openTodaysNoteFirst(now: Date = Date()) {
        guard let daily = dailyNotes else { return }
        let today = openTodaysNote(now: now, unlessAnotherOpens: true)
        showNothingUntil(Task { _ = await today.value }, opening: daily.url(for: now))
    }

    #if os(iOS)
    /// Back in front on a later day than the last time, with a day's note on screen: today's opens in its place.
    func cameToFront(now: Date = Date()) {
        defer { lastInFront = now }
        guard let last = lastInFront, Calendar.current.startOfDay(for: now) > last,
              let url = currentURL, dailyNotes?.date(from: url) != nil else { return }
        openTodaysNote(now: now)
    }
    #endif

    /// Opens today's note, making it first when there is none. Made after the changes to files asked for before it, so
    /// asking twice opens the one note. A note there already, with no change to files under way, opens at once: as Leaf
    /// starts, in the window's first frame. `unlessAnotherOpens`: as Leaf starts, a note made meanwhile isn't opened
    /// over one you opened while it was being made.
    @discardableResult
    func openTodaysNote(now: Date = Date(), unlessAnotherOpens: Bool = false) -> Task<URL?, Never> {
        guard let daily = dailyNotes else {
            beep()
            return Task { nil }
        }
        let planned = daily.url(for: now)
        if changesUnderWay == 0, FileManager.default.fileExists(atPath: planned.path) {
            open(planned)
            return Task { planned }
        }
        return changeFiles { [self] follow in
            let url = follow(planned)
            let made = await Task.detached(priority: .userInitiated) { Self.makeDailyNote(at: url, daily: daily, date: now) }.value
            switch made {
            case .failed:
                report("Today’s note couldn’t be made.", "Leaf can’t write in “\(folderName(url.deletingLastPathComponent()))”.")
                return nil
            case .existing:
                guard !unlessAnotherOpens || currentURL == nil else { return url }
                openDailyNote(at: url)
            case .made(let text, let folder, let listing):
                showChanges(in: [folder], adding: listing.map { [$0] } ?? [])
                guard !unlessAnotherOpens || currentURL == nil else { return url }
                open(url, at: .line(DailyNotes.caretLine(in: text)))
            }
            return url
        }
    }

    /// Opens the nearest daily note before or after the one open, or today when another file is open; after the last
    /// one before today, today's. Nil, with a beep, when there is none.
    @discardableResult
    func openDailyNote(_ direction: DailyNotes.Direction) -> Task<URL?, Never> {
        guard let daily = dailyNotes else {
            beep()
            return Task { nil }
        }
        let day = currentURL.flatMap { daily.date(from: $0) } ?? Date()
        return Task { [self] in
            let notes = await Task.detached(priority: .userInitiated) { daily.notes() }.value
            guard let url = DailyNotes.neighbor(of: day, direction, among: notes) else {
                // Today's note left empty was deleted on the way back: it is made again.
                if direction == .next, day < Calendar.current.startOfDay(for: Date()) { return await openTodaysNote().value }
                beep()
                return nil
            }
            openDailyNote(at: url)
            return url
        }
    }

    private func openDailyNote(at url: URL) {
        if FileManager.default.fileExists(atPath: url.path) { return open(url) }
        // Only iCloud's stand-in: a coordinated read brings the note down, and it opens then.
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        NSFileCoordinator().coordinate(with: [.readingIntent(with: url)], queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.open(url) }
        }
    }

    /// Writes a day's note from the template, with the folders the format names, unless it is there already, also
    /// only as iCloud's stand-in. The file is made only if no other is there by then, so it never takes the place of one.
    nonisolated static func makeDailyNote(at url: URL, daily: DailyNotes, date: Date) -> DailyNoteFile {
        guard !FileOperations.exists(url) else { return .existing }
        let folder = url.deletingLastPathComponent()
        var firstMade: URL?
        var probe = folder
        while probe.path != "/", !FileManager.default.fileExists(atPath: probe.path) {
            firstMade = probe
            probe = probe.deletingLastPathComponent()
        }
        if firstMade != nil, (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) == nil { return .failed }
        let text = daily.render(daily.templateURL.flatMap(NoteDocument.read) ?? "", date: date)
        var outcome = DailyNoteFile.failed
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: nil) { url in
            do {
                try Data(text.utf8).write(to: url, options: .withoutOverwriting)
                outcome = .made(text: text, folder: probe, listing: FileNode.listing(of: firstMade ?? url))
            } catch CocoaError.fileWriteFileExists {
                outcome = .existing
            } catch {}
        }
        if case .made = outcome { NoteHistory.shared.made(url) }
        return outcome
    }
}
